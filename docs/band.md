# The Whoop band

The iPhone app (`ios/`) reads the Whoop band over Bluetooth and uploads what it
drains to Domestique. The app moves bytes; Domestique decodes them
(`internal/band`) and works out the numbers. The product side is in spec.md,
iPhone App, and the app in [docs/iphone-app.md](iphone-app.md).

The byte layouts follow OpenStrap's protocol notes
([OpenStrap/research](https://github.com/OpenStrap/research), MIT). OpenStrap's
`protocol` and `analytics` repos are AGPL: don't copy from them.

## Upload

`POST /v1/band/frames`, through Outpost with a personal access token
(`Authorization: Bearer opat_…`), with `Content-Type: application/json`
(anything else gets a 415), at most 16 MB per request:

```json
{
  "gen": 4,
  "device": "an opaque id the phone picks for the band",
  "frames": ["qgAA…", "…"]
}
```

- `gen`: `4` for the WHOOP 4.0, `5` for the 5.0 and MG. It decides the envelope.
- `frames`: base64, one complete frame per entry, exactly as reassembled from
  the band's notifications: start byte, header, padded payload and CRC-32.
  Send every frame from the data and event characteristics, in order; the
  phone doesn't need to filter.

The upload is kept as a raw file before it's read. A `200` means it's stored and
the phone may let its copy go; anything else, keep it and try again later.
Sending the same upload twice is harmless.

```json
{"frames": 3605, "bad": 0, "samples": 3600, "hr": 3412, "clockless": 0, "undecoded": 0}
```

- `bad`: frames that failed their checksums. They're kept in the raw file.
- `clockless`: records stamped before 2020, from a band whose clock wasn't set
  after its battery died. The phone should set the clock when it connects.
- `undecoded`: history records in a layout Domestique doesn't read yet (all of
  the 5.0's, for now). Kept, and read once a decoder exists.

Heart rate goes into the same stream as `POST /v1/hr` with source `band`, and
the strength sessions it covers are re-analysed.

## What the phone does

1. Connect and subscribe to the command-response, event and data
   characteristics.
2. Set the clock (`SET_CLOCK`, opcode `0x0A`: u32 epoch seconds and a u32 zero).
3. Start the drain (`SEND_HISTORICAL_DATA`, `0x16`). The band sends history
   records (`0x2F`) in batches, each closed by a `HistoryEnd` marker (`0x31`,
   sub-type 2).
4. For each batch: write its frames to the phone's own store, **then** send the
   acknowledgement: `[0x23][seq][0x17][0x01]` and the marker's 8-byte token
   (`inner[13:21]`). Without it the band resends the batch, so a crash before
   saving loses nothing.
5. Stop at `HistoryComplete` (sub-type 3), which isn't acknowledged.
6. Upload, and delete the phone's copy 7 days after a `200`.

The phone keeps each batch as one file under Application Support/Band (left
out of backups): in `pending/` until Domestique answers `200`, then in `sent/`,
deleted 7 days later.

`internal/band` builds and checks these frames (`Ack`, `SetClock`, `Parse`,
`Reassembler`); its tests are the reference for the Swift side.

**Only an allowlist is sent:** reads, the clock, the drain and live heart rate
(`Opcode.allowed` in BandKit). Everything else can't be built, including flash
trim (`0x19`), reboot and power cycle, firmware loads, DFU, ship mode,
high-frequency sync (`0x60`, drains the battery) and persistent optical
(`0x9A`, leaves the LED stuck on until a reboot). A command joins the list only
with a test.

## Envelopes

| | 4.0 | 5.0 / MG |
|---|---|---|
| Service | `61080001-8d6d-82b8-614a-1c8cb0f8dcc6` | `fd4b0001-cce1-4033-93ce-002d5875f58a` |
| Header | `AA`, u16 length, CRC-8 (poly 0x07) of the length | `AA 01`, u16 length, `00 01`, CRC-16/MODBUS of those six bytes |
| Then | payload padded to a multiple of 4, CRC-32 (zlib) of it | the same |

The length counts the padded payload and its CRC-32. Characteristics are the
service's UUID with `0002` (commands to the band), `0003` (responses), `0004`
(events) and `0005` (data).

## The 4.0's 1 Hz record

History record type 24, offsets into the payload:

| Bytes | Field |
|---|---|
| `[0]` | `0x2F` |
| `[1]` | record type, 24 |
| `[3:7]` | u32 counter |
| `[7:11]` | u32 Unix seconds |
| `[17]` | heart rate, bpm; 0 means no reading |
| `[18]`, `[19:27]` | count of beat-to-beat intervals (0–4), then i16 ms each |
| `[36:48]` | accelerometer, 3 × float32 g |

The rest is optical and temperature ADC counts with no calibration; the raw
file keeps them.

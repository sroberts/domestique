# The Whoop band

The iPhone app (`apple/`; the iPad and Mac apps never touch the band) reads the Whoop band over Bluetooth and uploads what it
drains to Domestique. The app moves bytes; Domestique decodes them
(`internal/band`) and works out the numbers. The product side is in spec.md,
iPhone App, and the app in [docs/iphone-app.md](iphone-app.md).

The byte layouts follow OpenStrap's protocol notes
([OpenStrap/research](https://github.com/OpenStrap/research), MIT), and live
heart rate also follows the packets published in
[bWanShiTong/reverse-engineering-whoop-post](https://github.com/bWanShiTong/reverse-engineering-whoop-post)
(no licence: facts only, no code). OpenStrap's `protocol` and `analytics` repos
are AGPL: don't copy from them.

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

## Live heart rate

While a live session is open the phone asks the band for heart rate once a
second. It isn't uploaded on its own: Domestique gets the same seconds from
the next drain's history records.

- **Toggle:** `TOGGLE_REALTIME_HR`, opcode `0x03`, one byte: `0x01` on,
  `0x00` off. An ordinary command, so `[0x23][seq][0x03][on]`.
- **Packet:** type `0x28` on the data characteristic (`…0005`), about 1 Hz.
  Offsets into the payload:

| Bytes | Field |
|---|---|
| `[0]` | `0x28` |
| `[1]` | `0x02` in every published packet; the app reads no other value |
| `[2:6]` | u32 Unix seconds |
| `[6:8]` | not known |
| `[8]` | heart rate, bpm; 0 means no reading |
| `[9]`, `[10:18]` | count of beat-to-beat intervals (0–4), then u16 each |
| `[18:20]` | not known (`01 01` in every published packet) |

The intervals follow the history record's shape, but their unit isn't
published: the app reads them as ms and nothing uses them yet.

**Status: confirmed for the 4.0, off for the 5.0.** The 4.0's toggle bytes
and a run of 0x28 packets, captured from the Whoop app, are published in
[bWanShiTong/reverse-engineering-whoop-post](https://github.com/bWanShiTong/reverse-engineering-whoop-post)
("Health Monitor"); their CRCs check against this envelope, and BandKit's
tests rebuild the toggles byte for byte.
[OpenStrap/research](https://github.com/OpenStrap/research) (`PROTOCOL.md`)
agrees that type `0x28` is the small live record and carries heart rate.
Nothing published covers the 5.0's, so `Realtime.layoutConfirmed(.five)` is
false and the app never turns it on there.

Live heart rate and drains take turns. History frames and live packets share
the data characteristic, and a drain's stall check counts any frame, so the
band streams only between drains. While live heart rate is wanted, drains
the app would start on its own wait; "Sync now" turns it off, drains, then
turns it back on. A live packet that does land in a drain is uploaded with
it and skipped by Domestique, like any frame that isn't a history record.

The 4.0 also has a "broadcast heart rate" setting (opcode `0x0E`) that
exposes the standard Heart Rate service (`0x180D`, measurement `0x2A37`) to
other devices. The app doesn't use it: `0x0E` isn't on the allowlist, and it
changes a band setting rather than streaming to this connection.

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

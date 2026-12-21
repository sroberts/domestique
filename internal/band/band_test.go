package band

import (
	"bytes"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"math"
	"testing"
)

func TestCRCCheckValues(t *testing.T) {
	// The catalogue check values for "123456789".
	if got := crc8([]byte("123456789")); got != 0xF4 {
		t.Errorf("crc8 = %#x, want 0xf4", got)
	}
	if got := crc16Modbus([]byte("123456789")); got != 0x4B37 {
		t.Errorf("crc16 = %#x, want 0x4b37", got)
	}
}

// sampleInner builds a made-up type-24 record.
func sampleInner(counter uint32, unix uint32, hr byte, rr []int16, accel [3]float32) []byte {
	in := make([]byte, 96)
	in[0], in[1], in[2] = TypeHistorical, 24, 0x05
	binary.LittleEndian.PutUint32(in[3:], counter)
	binary.LittleEndian.PutUint32(in[7:], unix)
	in[17] = hr
	in[18] = byte(len(rr))
	for i, v := range rr {
		binary.LittleEndian.PutUint16(in[19+2*i:], uint16(v))
	}
	for i, v := range accel {
		binary.LittleEndian.PutUint32(in[36+4*i:], math.Float32bits(v))
	}
	return in
}

// The 4.0's opening packets as captured from a real band (OpenStrap/research,
// MIT): the envelope must reproduce them byte for byte.
func TestGen4Golden(t *testing.T) {
	for _, c := range []struct {
		inner []byte
		hex   string
	}{
		{[]byte{TypeCommand, 0, 0x23, 0}, "aa0800a823002300ada86a2d"}, // GET_HELLO_HARVARD
		{[]byte{TypeCommand, 1, 0x4C, 0}, "aa0800a823014c00f2b5cdce"}, // GET_ADVERTISING_NAME
		{[]byte{TypeCommand, 2, 0x22, 0}, "aa0800a823022200824df537"}, // GET_DATA_RANGE
		{[]byte{TypeCommand, 3, 0x43, 1}, "aa0800a823034301c54dd63d"}, // GET_ALARM_TIME
		{[]byte{TypeCommand, 4, 0x16, 0}, "aa0800a823041600c7c25288"}, // SEND_HISTORICAL_DATA
	} {
		if got := hex.EncodeToString(Build(Gen4, c.inner)); got != c.hex {
			t.Errorf("%x: got %s, want %s", c.inner, got, c.hex)
		}
	}
}

func TestRoundTripBothGens(t *testing.T) {
	inner := []byte{TypeEvent, 7, EventWristOn, 0, 1, 2, 3, 4, 5} // odd length: padded
	for _, g := range []Gen{Gen4, Gen5} {
		raw := Build(g, inner)
		if raw[0] != sof || len(raw) != g.HeaderLen()+12+4 {
			t.Fatalf("gen %d: frame %x", g, raw)
		}
		f, err := Parse(g, raw)
		if err != nil {
			t.Fatalf("gen %d: %v", g, err)
		}
		if !bytes.Equal(f.Inner[:len(inner)], inner) || len(f.Inner)%4 != 0 {
			t.Errorf("gen %d: inner %x", g, f.Inner)
		}
		// The other generation's parser refuses it.
		other := Gen5
		if g == Gen5 {
			other = Gen4
		}
		if _, err := Parse(other, raw); err == nil {
			t.Errorf("gen %d frame parsed as gen %d", g, other)
		}
	}
}

func TestParseRejects(t *testing.T) {
	raw := Build(Gen4, sampleInner(1, 1_800_000_000, 60, nil, [3]float32{}))
	bad := append([]byte(nil), raw...)
	bad[20] ^= 0xFF
	if _, err := Parse(Gen4, bad); !errors.Is(err, ErrCRC) {
		t.Errorf("payload flip: %v", err)
	}
	hdr := append([]byte(nil), raw...)
	hdr[3] ^= 0x01
	if _, err := Parse(Gen4, hdr); !errors.Is(err, ErrCRC) {
		t.Errorf("header flip: %v", err)
	}
	if _, err := Parse(Gen4, raw[:len(raw)-1]); !errors.Is(err, ErrShort) {
		t.Errorf("truncated: %v", err)
	}
	if _, err := Parse(Gen4, append([]byte{0x00}, raw...)); !errors.Is(err, ErrHeader) {
		t.Errorf("no SOF: %v", err)
	}
	if _, err := Parse(Gen4, []byte{sof, 1}); !errors.Is(err, ErrShort) {
		t.Errorf("tiny: %v", err)
	}
}

func TestDecodeSample(t *testing.T) {
	in := sampleInner(42, 1_800_000_000, 58, []int16{1010, -3, 1040}, [3]float32{0.1, -0.2, 0.97})
	s, ok := DecodeSample(Frame{Inner: in})
	if !ok {
		t.Fatal("not decoded")
	}
	if s.Counter != 42 || s.Unix != 1_800_000_000 || s.HR != 58 {
		t.Errorf("header: %+v", s)
	}
	if len(s.RR) != 2 || s.RR[0] != 1010 || s.RR[1] != 1040 {
		t.Errorf("rr (non-positive dropped): %v", s.RR)
	}
	if math.Abs(s.Accel[2]-0.97) > 1e-6 {
		t.Errorf("accel: %v", s.Accel)
	}
	// A count past four reads only the four slots the record has.
	in[18] = 200
	if s, ok := DecodeSample(Frame{Inner: in}); !ok || len(s.RR) > 4 {
		t.Errorf("clamped rr: %v %v", ok, s.RR)
	}
	for name, x := range map[string][]byte{
		"short":       in[:80],
		"version":     append([]byte{TypeHistorical, 18}, in[2:]...),
		"not history": append([]byte{TypeEvent}, in[1:]...),
	} {
		if _, ok := DecodeSample(Frame{Inner: x}); ok {
			t.Errorf("%s decoded", name)
		}
	}
}

func TestMarkersAndAck(t *testing.T) {
	end := make([]byte, 24)
	end[0], end[2] = TypeMetadata, HistoryEnd
	token := []byte{1, 2, 3, 4, 5, 6, 7, 8}
	copy(end[13:], token)
	kind, got, ok := Marker(Frame{Inner: end})
	if !ok || kind != HistoryEnd || !bytes.Equal(got, token) {
		t.Fatalf("marker: %d %x %v", kind, got, ok)
	}
	if _, _, ok := Marker(Frame{Inner: end[:15]}); ok {
		t.Error("short HistoryEnd accepted")
	}
	if kind, tok, ok := Marker(Frame{Inner: []byte{TypeMetadata, 0, HistoryComplete}}); !ok || kind != HistoryComplete || tok != nil {
		t.Errorf("complete: %d %x %v", kind, tok, ok)
	}
	if _, _, ok := Marker(Frame{Inner: []byte{TypeEvent, 0, 2}}); ok {
		t.Error("event read as marker")
	}

	ack := Ack(Gen4, 9, token)
	if len(ack) != 20 { // 4 header + 12 inner + 4 CRC
		t.Fatalf("ack length %d", len(ack))
	}
	f, err := Parse(Gen4, ack)
	if err != nil {
		t.Fatal(err)
	}
	if want := append([]byte{TypeCommand, 9, CmdHistoricalResult, 1}, token...); !bytes.Equal(f.Inner, want) {
		t.Errorf("ack inner %x", f.Inner)
	}

	clk, err := Parse(Gen5, SetClock(Gen5, 1, 1_800_000_000))
	if err != nil || clk.Inner[2] != CmdSetClock || binary.LittleEndian.Uint32(clk.Inner[3:]) != 1_800_000_000 {
		t.Errorf("set clock: %x %v", clk.Inner, err)
	}
}

func TestDecodeEvent(t *testing.T) {
	in := []byte{TypeEvent, 3, EventWristOff, 0, 0, 0, 0, 0}
	binary.LittleEndian.PutUint32(in[4:], 1_800_000_100)
	e, ok := DecodeEvent(Frame{Inner: in})
	if !ok || e.ID != EventWristOff || e.Unix != 1_800_000_100 {
		t.Errorf("event: %+v %v", e, ok)
	}
	if _, ok := DecodeEvent(Frame{Inner: in[:6]}); ok {
		t.Error("short event decoded")
	}
}

func TestReassembler(t *testing.T) {
	for _, g := range []Gen{Gen4, Gen5} {
		// Records whose payload is full of 0xAA, so a split lands on one.
		a := sampleInner(1, 1_800_000_000, 0xAA, []int16{-21846}, [3]float32{})
		for i := 60; i < 96; i++ {
			a[i] = sof
		}
		b := sampleInner(2, 1_800_000_001, 61, nil, [3]float32{})
		var stream []byte
		stream = append(stream, 0x13, sof, 0x77) // mid-record subscribe: junk first
		stream = append(stream, Build(g, a)...)
		stream = append(stream, 0, 0, 0) // inter-record padding
		stream = append(stream, Build(g, b)...)
		corrupt := Build(g, b)
		corrupt[len(corrupt)-1] ^= 0xFF
		stream = append(stream, corrupt...)

		for _, mtu := range []int{1, 7, 20, 244, len(stream)} {
			r := &Reassembler{Gen: g}
			var got []Frame
			for i := 0; i < len(stream); i += mtu {
				got = append(got, r.Feed(stream[i:min(i+mtu, len(stream))])...)
			}
			if len(got) != 2 {
				t.Fatalf("gen %d mtu %d: %d frames", g, mtu, len(got))
			}
			s0, _ := DecodeSample(got[0])
			s1, _ := DecodeSample(got[1])
			if s0.Counter != 1 || s0.HR != 0xAA || s1.Counter != 2 {
				t.Errorf("gen %d mtu %d: %+v %+v", g, mtu, s0, s1)
			}
			if r.Dropped == 0 {
				t.Errorf("gen %d mtu %d: junk and the bad frame not counted", g, mtu)
			}
		}
	}
}

func TestReassemblerBounded(t *testing.T) {
	r := &Reassembler{Gen: Gen4}
	// A plausible header that promises more than ever arrives, then junk.
	head := Build(Gen4, make([]byte, 3000))[:4]
	r.Feed(head)
	for range 10 {
		r.Feed(bytes.Repeat([]byte{0x01}, 1000))
	}
	if len(r.buf) > 2*maxFrame {
		t.Errorf("buffer grew to %d", len(r.buf))
	}
}

package band

import (
	"encoding/binary"
	"testing"
)

// falseHeader is a header that passes its check and declares declared bytes,
// as junk does by chance.
func falseHeader(g Gen, declared int) []byte {
	return Build(g, make([]byte, declared-4))[:g.HeaderLen()]
}

// resyncRecords are three records whose payloads are full of 0xAA.
func resyncRecords(g Gen) [][]byte {
	var out [][]byte
	for c := range uint32(3) {
		in := sampleInner(c+1, 1_800_000_000+c, 60, nil, [3]float32{})
		for i := 40; i < 96; i++ {
			in[i] = sof
		}
		out = append(out, Build(g, in))
	}
	return out
}

func counters(fs []Frame) []uint32 {
	var out []uint32
	for _, f := range fs {
		out = append(out, binary.LittleEndian.Uint32(f.Inner[3:]))
	}
	return out
}

// A false header must not swallow the real frames inside the span it claims,
// whether that span ends inside them (CRC-32 fails) or past the end of what
// has arrived (it would wait).
func TestReassemblerFalseHeader(t *testing.T) {
	for _, g := range []Gen{Gen4, Gen5} {
		for _, declared := range []int{40, 200, 3000} {
			stream := append([]byte{0x13}, falseHeader(g, declared)...)
			for _, rec := range resyncRecords(g) {
				stream = append(stream, rec...)
			}
			for _, mtu := range []int{1, 7, 20, 244, len(stream)} {
				r := &Reassembler{Gen: g}
				var got []Frame
				for i := 0; i < len(stream); i += mtu {
					got = append(got, r.Feed(stream[i:min(i+mtu, len(stream))])...)
				}
				if c := counters(got); len(c) != 3 || c[0] != 1 || c[1] != 2 || c[2] != 3 {
					t.Errorf("gen %d declared %d mtu %d: counters %v", g, declared, mtu, c)
				}
				if r.Dropped == 0 {
					t.Errorf("gen %d declared %d mtu %d: false header not counted", g, declared, mtu)
				}
			}
		}
	}
}

// A real frame behind a false header comes out as soon as it's whole, not
// once the false header's span has arrived.
func TestReassemblerFalseHeaderNoStall(t *testing.T) {
	for _, g := range []Gen{Gen4, Gen5} {
		rec := resyncRecords(g)[0]
		r := &Reassembler{Gen: g}
		if got := r.Feed(append(falseHeader(g, 3000), rec...)); len(got) != 1 {
			t.Errorf("gen %d: %d frames, want 1", g, len(got))
		}
	}
}

// A real frame still arriving isn't given up on: its payload's 0xAA bytes
// don't start a whole frame.
func TestReassemblerWaitsForRealFrame(t *testing.T) {
	for _, g := range []Gen{Gen4, Gen5} {
		rec := resyncRecords(g)[0]
		r := &Reassembler{Gen: g}
		if got := r.Feed(rec[:len(rec)-1]); len(got) != 0 {
			t.Fatalf("gen %d: %d frames from a partial record", g, len(got))
		}
		if got := r.Feed(rec[len(rec)-1:]); len(got) != 1 || r.Dropped != 0 {
			t.Errorf("gen %d: %d frames, %d dropped", g, len(got), r.Dropped)
		}
	}
}

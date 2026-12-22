package band

import (
	"encoding/binary"
	"math"
)

// Packet types (Inner[0]).
const (
	TypeCommand         = 0x23 // phone to band
	TypeCommandResponse = 0x24
	TypeRealtime        = 0x28
	TypeRealtimeRaw     = 0x2B
	TypeHistorical      = 0x2F // flash records during a sync
	TypeEvent           = 0x30
	TypeMetadata        = 0x31 // sync markers
)

// Sync markers (Inner[2] of a metadata packet).
const (
	HistoryStart    = 1
	HistoryEnd      = 2 // acknowledge with its token
	HistoryComplete = 3 // drained; don't acknowledge
)

// Commands used here (Inner[2] of a command packet).
const (
	CmdSetClock         = 0x0A
	CmdHistoricalResult = 0x17
)

// Events this package names (u16 at Inner[2:4]).
const (
	EventWristOn  = 9
	EventWristOff = 10
	EventRTCLost  = 13 // the battery died and the clock reset
)

// Sample is one second of the 4.0's history record (type 24). Heart rate,
// the clock and beat-to-beat intervals are verified on worn bands; the
// accelerometer is empirical. Optical channels are relative ADC counts
// with no calibration, so they aren't decoded here: the raw frame keeps them.
type Sample struct {
	Unix    int64      // seconds, by the band's clock as the phone set it
	Counter uint32     // +1 per record
	HR      int        // bpm; 0 means no reading (off the wrist), never a value
	RR      []int      // beat-to-beat intervals, ms (0 to 4 a second)
	Accel   [3]float64 // g; magnitude about 1 at rest
}

// r24Len is the shortest type-24 record every decoded field fits in.
const r24Len = 89

// DecodeSample reads a 4.0 history record. ok is false for anything else,
// including other record versions, which stay undecoded rather than guessed.
func DecodeSample(f Frame) (Sample, bool) {
	in := f.Inner
	if len(in) < r24Len || in[0] != TypeHistorical || in[1] != 24 {
		return Sample{}, false
	}
	s := Sample{
		Counter: binary.LittleEndian.Uint32(in[3:]),
		Unix:    int64(binary.LittleEndian.Uint32(in[7:])),
		HR:      int(in[17]),
	}
	n := int(in[18])
	for i := range min(n, 4) {
		if v := int(int16(binary.LittleEndian.Uint16(in[19+2*i:]))); v > 0 {
			s.RR = append(s.RR, v)
		}
	}
	for i := range 3 {
		s.Accel[i] = float64(math.Float32frombits(binary.LittleEndian.Uint32(in[36+4*i:])))
	}
	return s, true
}

// Event is a discrete band event.
type Event struct {
	ID   int
	Unix int64
}

// DecodeEvent reads an event packet: [0x30][seq][id u16][unix u32]...
func DecodeEvent(f Frame) (Event, bool) {
	in := f.Inner
	if len(in) < 8 || in[0] != TypeEvent {
		return Event{}, false
	}
	return Event{ID: int(binary.LittleEndian.Uint16(in[2:])), Unix: int64(binary.LittleEndian.Uint32(in[4:]))}, true
}

// Marker reads a sync marker. For HistoryEnd, token is the 8 bytes the
// acknowledgement must echo exactly.
func Marker(f Frame) (kind int, token []byte, ok bool) {
	in := f.Inner
	if len(in) < 3 || in[0] != TypeMetadata {
		return 0, nil, false
	}
	kind = int(in[2])
	if kind == HistoryEnd {
		if len(in) < 21 {
			return 0, nil, false
		}
		token = in[13:21]
	}
	return kind, token, true
}

// Ack builds the acknowledgement for a HistoryEnd token. The band resends
// the batch until it gets one, so the phone sends it only once the batch is
// saved.
func Ack(g Gen, seq byte, token []byte) []byte {
	inner := append([]byte{TypeCommand, seq, CmdHistoricalResult, 0x01}, token...)
	return Build(g, inner)
}

// SetClock builds the command that sets the band's clock. The band forgets
// its clock when the battery dies, and every record after that is stamped
// from 1970 until it's set again.
func SetClock(g Gen, seq byte, unix int64) []byte {
	inner := []byte{TypeCommand, seq, CmdSetClock}
	inner = binary.LittleEndian.AppendUint32(inner, uint32(unix))
	inner = binary.LittleEndian.AppendUint32(inner, 0)
	return Build(g, inner)
}

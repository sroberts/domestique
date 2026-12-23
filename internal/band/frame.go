// Package band reads the Whoop band's Bluetooth frames: the envelope, the
// sync markers, events, and the 1 Hz history record. The iPhone app moves
// frames; everything here runs in Domestique (spec.md, iPhone App).
//
// The byte layouts follow OpenStrap's protocol notes (github.com/OpenStrap/research,
// MIT). No OpenStrap AGPL code is used.
package band

import (
	"encoding/binary"
	"errors"
	"hash/crc32"
)

// Gen is the band's generation, which decides the frame header.
type Gen int

const (
	Gen4 Gen = 4 // WHOOP 4.0: 4-byte header, CRC-8 over the length
	Gen5 Gen = 5 // WHOOP 5.0 and MG: 8-byte header, CRC-16/MODBUS over the first six bytes
)

const sof = 0xAA

// maxFrame bounds a declared length: the largest record (live R10) is about 2 KB.
const maxFrame = 4096

// HeaderLen is the envelope header's length for g.
func (g Gen) HeaderLen() int {
	if g == Gen5 {
		return 8
	}
	return 4
}

// Valid reports whether g is a generation this package reads.
func (g Gen) Valid() bool { return g == Gen4 || g == Gen5 }

// Frame is one checked envelope. Inner is the payload, padding included:
// [packet type][seq or record version][opcode, event or record type][body].
type Frame struct {
	Inner []byte
}

// Type is the packet type byte, or 0 for an empty frame.
func (f Frame) Type() byte {
	if len(f.Inner) == 0 {
		return 0
	}
	return f.Inner[0]
}

var (
	ErrShort  = errors.New("band: frame too short")
	ErrHeader = errors.New("band: bad frame header")
	ErrCRC    = errors.New("band: frame checksum mismatch")
)

// Build wraps inner in g's envelope, padding it to a multiple of four.
func Build(g Gen, inner []byte) []byte {
	padded := pad4(inner)
	declared := len(padded) + 4
	var out []byte
	if g == Gen5 {
		head := []byte{sof, 0x01, 0, 0, 0x00, 0x01}
		binary.LittleEndian.PutUint16(head[2:], uint16(declared))
		out = binary.LittleEndian.AppendUint16(head, crc16Modbus(head))
	} else {
		head := []byte{sof, 0, 0}
		binary.LittleEndian.PutUint16(head[1:], uint16(declared))
		out = append(head, crc8(head[1:3]))
	}
	out = append(out, padded...)
	return binary.LittleEndian.AppendUint32(out, crc32.ChecksumIEEE(padded))
}

// Parse checks one complete frame. Bytes past the declared length are ignored.
func Parse(g Gen, raw []byte) (Frame, error) {
	hl := g.HeaderLen()
	if len(raw) < hl+4 {
		return Frame{}, ErrShort
	}
	declared, err := declaredLen(g, raw)
	if err != nil {
		return Frame{}, err
	}
	if len(raw) < hl+declared {
		return Frame{}, ErrShort
	}
	inner := raw[hl : hl+declared-4]
	if binary.LittleEndian.Uint32(raw[hl+declared-4:]) != crc32.ChecksumIEEE(inner) {
		return Frame{}, ErrCRC
	}
	return Frame{Inner: inner}, nil
}

// declaredLen reads and checks the header: the length of the padded inner
// plus its trailing CRC-32.
func declaredLen(g Gen, raw []byte) (int, error) {
	if raw[0] != sof {
		return 0, ErrHeader
	}
	var n int
	if g == Gen5 {
		if raw[1] != 0x01 {
			return 0, ErrHeader
		}
		if binary.LittleEndian.Uint16(raw[6:]) != crc16Modbus(raw[:6]) {
			return 0, ErrCRC
		}
		n = int(binary.LittleEndian.Uint16(raw[2:]))
	} else {
		if raw[3] != crc8(raw[1:3]) {
			return 0, ErrCRC
		}
		n = int(binary.LittleEndian.Uint16(raw[1:]))
	}
	if n < 4 || g.HeaderLen()+n > maxFrame {
		return 0, ErrHeader
	}
	return n, nil
}

// Reassembler turns Bluetooth notifications back into frames. It splits by
// declared length, never by spotting 0xAA: sensor payloads are full of 0xAA
// and notification boundaries land on them.
//
// Junk can pass a header's check by chance (the 4.0's CRC-8 lets 1 in 256
// through), so a header whose frame fails its CRC-32 is skipped byte by byte,
// not by its declared length: real frames may sit inside the span it claims.
// Nor does it wait on a header whose frame is still short while a whole,
// checked frame starts after it.
type Reassembler struct {
	Gen Gen
	buf []byte
	// Dropped counts bytes skipped while finding the next frame, frames that
	// failed their checksum included.
	Dropped int
}

// Feed appends a notification and returns every complete frame in the buffer.
func (r *Reassembler) Feed(chunk []byte) []Frame {
	r.buf = append(r.buf, chunk...)
	hl := r.Gen.HeaderLen()
	var out []Frame
	for len(r.buf) >= hl+4 {
		f, err := Parse(r.Gen, r.buf)
		if err == nil {
			r.buf = r.buf[hl+len(f.Inner)+4:]
			f.Inner = append([]byte(nil), f.Inner...) // detach from buf
			out = append(out, f)
			// The band pads between records with zeros.
			i := 0
			for i < len(r.buf) && r.buf[i] == 0 {
				i++
			}
			r.buf = r.buf[i:]
			continue
		}
		if errors.Is(err, ErrShort) && !r.frameAhead() {
			break // the rest of this frame is still on its way
		}
		r.resync()
	}
	if len(r.buf) > 2*maxFrame { // never grow without bound
		r.Dropped += len(r.buf)
		r.buf = nil
	}
	return out
}

// frameAhead reports whether a whole frame that passes its checks starts
// after the head byte.
func (r *Reassembler) frameAhead() bool {
	for i := 1; i < len(r.buf); i++ {
		if r.buf[i] == sof {
			if _, err := Parse(r.Gen, r.buf[i:]); err == nil {
				return true
			}
		}
	}
	return false
}

// resync drops the head byte and skips to the next start-of-frame.
func (r *Reassembler) resync() {
	for i := 1; i < len(r.buf); i++ {
		if r.buf[i] == sof {
			r.Dropped += i
			r.buf = r.buf[i:]
			return
		}
	}
	r.Dropped += len(r.buf)
	r.buf = r.buf[:0]
}

func pad4(b []byte) []byte {
	out := append([]byte(nil), b...)
	for len(out)%4 != 0 {
		out = append(out, 0)
	}
	return out
}

// crc8 is CRC-8 with polynomial 0x07, initial value 0, unreflected.
func crc8(b []byte) byte {
	var c byte
	for _, x := range b {
		c ^= x
		for range 8 {
			if c&0x80 != 0 {
				c = c<<1 ^ 0x07
			} else {
				c <<= 1
			}
		}
	}
	return c
}

func crc16Modbus(b []byte) uint16 {
	c := uint16(0xFFFF)
	for _, x := range b {
		c ^= uint16(x)
		for range 8 {
			if c&1 != 0 {
				c = c>>1 ^ 0xA001
			} else {
				c >>= 1
			}
		}
	}
	return c
}

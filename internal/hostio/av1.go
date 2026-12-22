// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

package hostio

import (
	"bytes"
	"encoding/binary"

	"github.com/pion/rtp/codecs/av1/obu"
)

// Each AV1 access unit is a low-overhead OBU stream. Main 8-bit 4:2:0 is
// the common hardware profile for the desktop pipeline.
func AV1Format(frame []byte) (prefix [8]byte, ok bool) {
	for len(frame) > 0 {
		header, payload, _, remaining, valid := nextAV1OBU(frame)
		if !valid {
			return prefix, false
		}
		if header == obu.OBUSequenceHeader {
			return av1SequenceFormat(payload)
		}
		frame = remaining
	}
	return prefix, false
}

// AV1Picture validates the OBU envelope of a picture received from the capture
// worker. A malformed unit or unsupported sequence must never reach the RTP track.
func AV1Picture(frame []byte) bool {
	if len(frame) > MaxFrame-8 {
		return false
	}
	picture := false
	for len(frame) > 0 {
		kind, payload, _, remaining, ok := nextAV1OBU(frame)
		if !ok || frame[0]&0x81 != 0 {
			return false
		}
		if kind == obu.OBUSequenceHeader {
			if _, valid := av1SequenceFormat(payload); !valid {
				return false
			}
		}
		if (kind == obu.OBUFrame || kind == obu.OBUFrameHeader) && len(payload) != 0 {
			picture = true
		}
		frame = remaining
	}
	return picture
}

func nextAV1OBU(frame []byte) (kind obu.Type, payload, full, remaining []byte, ok bool) {
	header, err := obu.ParseOBUHeader(frame)
	if err != nil || !header.HasSizeField || len(frame) <= header.Size() {
		return
	}
	size, length, err := obu.ReadLeb128(frame[header.Size():])
	start := header.Size() + int(length)
	if err != nil || start > len(frame) || size > uint(len(frame)-start) {
		return
	}
	end := start + int(size)
	return header.Type, frame[start:end], frame[:end], frame[end:], true
}

type av1Bits struct {
	data []byte
	at   int
	bad  bool
}

func (b *av1Bits) read(count int) (value uint32) {
	if b.bad || count < 0 || b.at+count > len(b.data)*8 {
		b.bad = true
		return 0
	}
	for end := b.at + count; b.at < end; b.at++ {
		value = value<<1 | uint32(b.data[b.at>>3]>>(7-b.at&7)&1)
	}
	return value
}

func (b *av1Bits) uvlc() {
	zeros := 0
	for !b.bad && zeros < 32 && b.read(1) == 0 {
		zeros++
	}
	if zeros < 32 {
		b.read(zeros)
	}
}

// The pipe prefix is width, height (big endian), followed by the fixed
// four-byte AV1CodecConfigurationRecord. The keyframe itself carries the
// sequence OBU that a native decoder may also use in its configuration.
func av1SequenceFormat(data []byte) (prefix [8]byte, _ bool) {
	b := av1Bits{data: data}
	if b.read(3) != 0 {
		return prefix, false
	}
	b.read(1) // still_picture
	reduced := b.read(1) == 1
	var level, tier uint32
	if reduced {
		level = b.read(5)
	} else {
		var decoderModel bool
		var delayBits int
		if b.read(1) != 0 { // timing_info_present
			b.read(32)
			b.read(32)
			if b.read(1) != 0 {
				b.uvlc()
			}
			decoderModel = b.read(1) != 0
			if decoderModel {
				delayBits = int(b.read(5)) + 1
				b.read(32)
				b.read(10)
			}
		}
		initialDelay := b.read(1) != 0
		points := int(b.read(5)) + 1
		for i := 0; i < points; i++ {
			b.read(12)
			pointLevel := b.read(5)
			var pointTier uint32
			if pointLevel > 7 {
				pointTier = b.read(1)
			}
			if i == 0 {
				level, tier = pointLevel, pointTier
			}
			if decoderModel && b.read(1) != 0 {
				b.read(delayBits)
				b.read(delayBits)
				b.read(1)
			}
			if initialDelay && b.read(1) != 0 {
				b.read(4)
			}
		}
	}
	widthBits, heightBits := int(b.read(4))+1, int(b.read(4))+1
	width, height := b.read(widthBits)+1, b.read(heightBits)+1
	if !reduced && b.read(1) != 0 { // frame_id_numbers_present_flag
		b.read(7)
	}
	b.read(3) // superblock size, intra filters
	if !reduced {
		b.read(4) // inter tools
		orderHint := b.read(1) != 0
		if orderHint {
			b.read(2)
		}
		screenTools := uint32(2) // selected by each picture
		if b.read(1) == 0 {
			screenTools = b.read(1)
		}
		if screenTools != 0 && b.read(1) == 0 {
			b.read(1)
		}
		if orderHint {
			b.read(3)
		}
	}
	b.read(3) // superres, CDEF, restoration
	highBitDepth, mono := b.read(1), b.read(1)
	var primaries, transfer, matrix uint32
	if b.read(1) != 0 {
		primaries, transfer, matrix = b.read(8), b.read(8), b.read(8)
	}
	if highBitDepth != 0 || mono != 0 || (primaries == 1 && transfer == 13 && matrix == 0) {
		return prefix, false
	}
	b.read(1) // color range
	chromaPosition := b.read(2)
	b.read(2) // separate_uv_delta_q, film_grain_params_present
	if b.bad || width > 8192 || height > 8192 {
		return prefix, false
	}
	binary.BigEndian.PutUint16(prefix[:2], uint16(width))
	binary.BigEndian.PutUint16(prefix[2:4], uint16(height))
	copy(prefix[4:], []byte{0x81, byte(level), byte(tier<<7) | 0x0c | byte(chromaPosition), 0})
	return prefix, true
}

// A private ITU-T T.35 metadata OBU binds the first frame from a new display
// to its transaction. The viewer removes the OBU before native decoding.
var av1DisplayTag = []byte{4, 0xff, 0xff, 'O', 'p', 'e', 'n', 'U', 'U', 'D', 'i', 's', 'p', 'l', 'a', 'y', 1}

func MarkAV1DisplayFrame(frame []byte, id string) []byte {
	if !ValidDisplayID(id) {
		return frame
	}
	size := len(av1DisplayTag) + len(id) + 1
	if len(frame)+size+8 > MaxFrame {
		return frame
	}
	frame = append(frame, byte(obu.OBUMetadata)<<3|2)
	frame = append(frame, obu.WriteToLeb128(uint(size))...)
	frame = append(frame, av1DisplayTag...)
	frame = append(frame, id...)
	return append(frame, 0x80)
}

func AV1DisplayFrame(frame []byte) ([]byte, string) {
	for remainder := frame; len(remainder) != 0; {
		kind, payload, unit, rest, ok := nextAV1OBU(remainder)
		if !ok {
			return frame, ""
		}
		if kind == obu.OBUMetadata && len(payload) > len(av1DisplayTag)+1 &&
			bytes.HasPrefix(payload, av1DisplayTag) && payload[len(payload)-1] == 0x80 {
			id := string(payload[len(av1DisplayTag) : len(payload)-1])
			if ValidDisplayID(id) {
				start := len(frame) - len(remainder)
				out := make([]byte, 0, len(frame)-len(unit))
				out = append(out, frame[:start]...)
				return append(out, rest...), id
			}
		}
		remainder = rest
	}
	return frame, ""
}

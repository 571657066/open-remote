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
	"strconv"
	"strings"

	"github.com/pion/webrtc/v4"
)

// The built-in HEVC track is Main. Give each optional profile its own
// payload type so an older peer can keep using the original Main track.
func HEVCColorRTP(codec string) webrtc.RTPCodecParameters {
	param, pt := "2", webrtc.PayloadType(118)
	if codec == CodecHEVC444 {
		param, pt = "4", 120
	}
	return webrtc.RTPCodecParameters{
		RTPCodecCapability: webrtc.RTPCodecCapability{
			MimeType: webrtc.MimeTypeH265, ClockRate: 90000,
			SDPFmtpLine:  "profile-id=" + param + ";tier-flag=0;tx-mode=SRST",
			RTCPFeedback: []webrtc.RTCPFeedback{{Type: "nack"}, {Type: "nack", Parameter: "pli"}, {Type: "ccm", Parameter: "fir"}},
		},
		PayloadType: pt,
	}
}

func RegisterHEVCColor(engine *webrtc.MediaEngine) error {
	for _, codec := range []string{CodecHEVCHDR, CodecHEVC444} {
		for _, params := range HEVCColorRTPWithRTX(codec) {
			if err := engine.RegisterCodec(params, webrtc.RTPCodecTypeVideo); err != nil {
				return err
			}
		}
	}
	return nil
}

func HEVCColorRTPWithRTX(codec string) []webrtc.RTPCodecParameters {
	primary := HEVCColorRTP(codec)
	rtx := webrtc.RTPCodecParameters{
		RTPCodecCapability: webrtc.RTPCodecCapability{
			MimeType: webrtc.MimeTypeRTX, ClockRate: 90000, SDPFmtpLine: "apt=" + strconv.Itoa(int(primary.PayloadType)),
		},
		PayloadType: primary.PayloadType + 1,
	}
	return []webrtc.RTPCodecParameters{primary, rtx}
}

func HEVCCodecFromFMTP(fmtp string) string {
	for _, part := range strings.Split(fmtp, ";") {
		key, value, ok := strings.Cut(part, "=")
		if !ok || !strings.EqualFold(strings.TrimSpace(key), "profile-id") {
			continue
		}
		switch strings.TrimSpace(value) {
		case "1":
			return CodecH265
		case "2":
			return CodecHEVCHDR
		case "4":
			return CodecHEVC444
		default:
			return ""
		}
	}
	return CodecH265
}

// MatchesHEVCColor checks the SPS rather than assuming a driver honored its
// requested profile and input format.
func MatchesHEVCColor(frame []byte, codec string) bool {
	if !IsHEVCColor(codec) {
		return false
	}
	prefix := []byte{0, 0, 1}
	for {
		start := bytes.Index(frame, prefix)
		if start < 0 || start+5 >= len(frame) {
			return false
		}
		frame = frame[start+3:]
		if frame[0]>>1&63 != 33 || frame[1] != 1 {
			continue
		}
		sps := frame[2:]
		if end := bytes.Index(sps, prefix); end >= 0 {
			sps = sps[:end]
		}
		if len(sps) > 4096 {
			return false
		}
		rbsp := make([]byte, 0, len(sps))
		zeros := 0
		for _, n := range sps {
			if zeros == 2 && n == 3 {
				zeros = 0
				continue
			}
			rbsp = append(rbsp, n)
			if n == 0 {
				zeros++
			} else {
				zeros = 0
			}
		}
		b := hevcBits{data: rbsp}
		b.read(4)
		sublayers := b.read(3)
		b.read(1)
		b.read(3)
		profile := b.read(5)
		b.skip(88)
		var present [7]uint32
		for i := uint32(0); i < sublayers; i++ {
			present[i] = b.read(2)
		}
		if sublayers > 0 {
			b.skip(int(8-sublayers) * 2)
		}
		for _, flags := range present[:sublayers] {
			if flags&2 != 0 {
				b.skip(88)
			}
			if flags&1 != 0 {
				b.skip(8)
			}
		}
		b.ue()
		chroma := b.ue()
		if chroma == 3 && b.read(1) != 0 {
			return false
		}
		width, height := b.ue(), b.ue()
		if b.read(1) != 0 {
			for i := 0; i < 4; i++ {
				b.ue()
			}
		}
		luma, color := b.ue(), b.ue()
		if b.invalid || width == 0 || height == 0 || width > 8192 || height > 8192 {
			return false
		}
		if codec == CodecHEVCHDR {
			return profile == 2 && chroma == 1 && luma == 2 && color == 2 && b.hdrVUI(sublayers)
		}
		return profile == 4 && chroma == 3 && luma == 0 && color == 0
	}
}

// Walk the rest of the SPS to the VUI. Main 10 alone also describes SDR.
func (b *hevcBits) hdrVUI(sublayers uint32) bool {
	logPOC := b.ue()
	if logPOC > 12 {
		return false
	}
	layer := sublayers
	if b.read(1) != 0 {
		layer = 0
	}
	for ; layer <= sublayers; layer++ {
		b.ue()
		b.ue()
		b.ue()
	}
	for i := 0; i < 6; i++ {
		b.ue()
	}
	if b.read(1) != 0 && b.read(1) != 0 {
		for size := 0; size < 4; size++ {
			step, coefficients := 1, 64
			if size == 0 {
				coefficients = 16
			}
			if size == 3 {
				step = 3
			}
			for matrix := 0; matrix < 6; matrix += step {
				if b.read(1) == 0 {
					b.ue()
					continue
				}
				if size > 1 {
					b.ue()
				}
				for i := 0; i < coefficients; i++ {
					b.ue()
				}
			}
		}
	}
	b.skip(2)
	if b.read(1) != 0 {
		b.skip(8)
		b.ue()
		b.ue()
		b.skip(1)
	}
	refSets := b.ue()
	if refSets > 64 {
		return false
	}
	var deltas uint32
	for i := uint32(0); i < refSets; i++ {
		if i != 0 && b.read(1) != 0 {
			b.skip(1)
			b.ue()
			var count uint32
			for j := uint32(0); j <= deltas; j++ {
				if b.read(1) != 0 || b.read(1) != 0 {
					count++
				}
			}
			deltas = count
		} else {
			negative, positive := b.ue(), b.ue()
			if negative > 32 || positive > 32 {
				return false
			}
			deltas = negative + positive
			for j := uint32(0); j < deltas; j++ {
				b.ue()
				b.skip(1)
			}
		}
	}
	if b.read(1) != 0 {
		longTerm := b.ue()
		if longTerm > 32 {
			return false
		}
		b.skip(int(longTerm * (logPOC + 5)))
	}
	b.skip(2)
	if b.read(1) == 0 {
		return false
	}
	if b.read(1) != 0 && b.read(8) == 255 {
		b.skip(32)
	}
	if b.read(1) != 0 {
		b.skip(1)
	}
	if b.read(1) == 0 {
		return false
	}
	b.skip(3)
	if b.read(1) != 0 || b.read(1) == 0 {
		return false
	}
	return b.read(8) == 9 && b.read(8) == 16 && b.read(8) == 9 && !b.invalid
}

type hevcBits struct {
	data    []byte
	pos     int
	invalid bool
}

func (b *hevcBits) skip(count int) {
	if count > len(b.data)*8-b.pos {
		b.invalid = true
		return
	}
	b.pos += count
}

func (b *hevcBits) read(count int) (out uint32) {
	start := b.pos
	b.skip(count)
	if b.invalid {
		return 0
	}
	for pos := start; pos < b.pos; pos++ {
		out = out<<1 | uint32((b.data[pos/8]>>(7-pos%8))&1)
	}
	return out
}

func (b *hevcBits) ue() uint32 {
	for zeros := 0; zeros < 31; zeros++ {
		if b.read(1) != 0 {
			return (1<<zeros - 1) + b.read(zeros)
		}
		if b.invalid {
			return 0
		}
	}
	b.invalid = true
	return 0
}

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

import "bytes"

// The marker is a standard user_data_unregistered SEI NAL. It travels in the
// same access unit as the first keyframe of the new screen, not on the control
// channel that can overtake video. The ASCII UUID and ID avoid start codes.
// Keep the existing marker ID for peers running older clients.
var displayUUID = []byte("ORDisplayMarker1")

// SEI NAL headers with payload type 5 (user_data_unregistered): H.264 SEI,
// and H.265 prefix SEI (type 39, layer 0, temporal id 1).
var (
	seiH264 = []byte{0, 0, 0, 1, 0x06, 0x05}
	seiH265 = []byte{0, 0, 0, 1, 0x4E, 0x01, 0x05}
)

// IsHEVC reports whether an Annex B access unit is H.265: our H.265
// keyframes always carry a VPS (NAL header 40 01), which H.264 never emits.
// Only meaningful for keyframes; every caller asks about one.
func IsHEVC(frame []byte) bool {
	for len(frame) > 0 {
		i := bytes.Index(frame, []byte{0, 0, 1})
		if i < 0 || i+4 >= len(frame) {
			return false
		}
		frame = frame[i+3:]
		if frame[0] == 0x40 && frame[1] == 0x01 {
			return true
		}
	}
	return false
}

// ContainsIDR reports a random access point: an H.264 IDR, or an H.265 IRAP
// picture (BLA/IDR/CRA, types 16-21) in an access unit with a VPS. H.265
// NAL headers are even bytes, so they never read as H.264 type 5.
func ContainsIDR(frame []byte) bool {
	hevc := IsHEVC(frame)
	for len(frame) > 0 {
		i := bytes.Index(frame, []byte{0, 0, 1})
		if i < 0 || i+3 >= len(frame) {
			return false
		}
		frame = frame[i+3:]
		if hevc {
			if t := frame[0] >> 1 & 0x3F; t >= 16 && t <= 21 {
				return true
			}
		} else if frame[0]&31 == 5 {
			return true
		}
	}
	return false
}

// seiMarker builds a user_data_unregistered SEI carrying [uuid] + [body] in
// the codec of [frame].
func seiMarker(frame, uuid, body []byte) []byte {
	return seiMarkerCodec(IsHEVC(frame), uuid, body)
}

// seiMarkerCodec builds a user_data_unregistered SEI using an explicit codec
// flag so H.265 non-IDR access units (which have no VPS) still get an H.265 SEI.
func seiMarkerCodec(hevc bool, uuid, body []byte) []byte {
	header := seiH264
	if hevc {
		header = seiH265
	}
	marker := append(append([]byte{}, header...), byte(len(uuid)+len(body)))
	marker = append(marker, uuid...)
	marker = append(marker, body...)
	return append(marker, 0x80)
}

// seiPayloads calls [visit] with the body after [uuid] of each matching
// marker until it returns true.
func seiPayloads(frame, uuid []byte, visit func(body []byte) bool) {
	for _, start := range [][]byte{seiH264, seiH265} {
		rest := frame
		for len(rest) > 0 {
			i := bytes.Index(rest, start)
			if i < 0 || i+len(start) >= len(rest) {
				break
			}
			payload := int(rest[i+len(start)])
			offset := i + len(start) + 1
			if payload >= len(uuid)+1 && offset+payload < len(rest) && bytes.Equal(rest[offset:offset+len(uuid)], uuid) && rest[offset+payload] == 0x80 {
				if visit(rest[offset+len(uuid) : offset+payload]) {
					return
				}
			}
			rest = rest[i+len(start):]
		}
	}
}

func MarkDisplayFrame(frame []byte, id string) []byte {
	if !ValidDisplayID(id) {
		return frame
	}
	marker := seiMarker(frame, displayUUID, []byte(id))
	return append(append(make([]byte, 0, len(frame)+len(marker)), marker...), frame...)
}

func DisplayFrameID(frame []byte) string {
	found := ""
	seiPayloads(frame, displayUUID, func(body []byte) bool {
		if ValidDisplayID(string(body)) {
			found = string(body)
			return true
		}
		return false
	})
	return found
}

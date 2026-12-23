// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package hostio

// The marker binds an IDR to the current route transaction and phase.
// It is a user_data_unregistered SEI NAL in the same access unit as the IDR.
// Keep the existing marker ID for peers running older clients.
var routeUUID = []byte("ORRouteMarker001")

func MarkRouteFrame(frame []byte, id, phase string) []byte {
	if !ValidDisplayID(id) || (phase != "staged" && phase != "commit" && phase != "rollback") || !ContainsIDR(frame) {
		return frame
	}
	kind := byte('c')
	if phase == "staged" {
		kind = 's'
	} else if phase == "rollback" {
		kind = 'r'
	}
	marker := seiMarker(frame, routeUUID, append([]byte{kind}, id...))
	return append(append(make([]byte, 0, len(frame)+len(marker)), marker...), frame...)
}

func RouteFrameID(frame []byte) (string, string) {
	var id, phase string
	seiPayloads(frame, routeUUID, func(body []byte) bool {
		if len(body) < 2 || !ValidDisplayID(string(body[1:])) {
			return false
		}
		switch body[0] {
		case 's':
			phase = "staged"
		case 'c':
			phase = "commit"
		case 'r':
			phase = "rollback"
		default:
			return false
		}
		id = string(body[1:])
		return true
	})
	return id, phase
}

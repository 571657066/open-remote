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
	"compress/zlib"
	"encoding/binary"
	"errors"
	"io"
)

const (
	CodecRGB = "rgb"
	CodecHDR = "hdr"

	ColorChannel      = "color-v1"
	ColorHeader       = 9
	ColorRGBMaxPixels = 2560 * 1600
	ColorHDRMaxPixels = 1920 * 1080
	ColorIPCMax       = ColorHeader + ColorHDRMaxPixels*8
	ColorWireMax      = 4 << 20
	ColorChunk        = 16 << 10
)

func IsColorCodec(codec string) bool { return codec == CodecRGB || codec == CodecHDR }

type ColorFormat struct {
	Codec                     string
	Width, Height, PixelBytes int
}

// Color IPC carries packed BGRA8 sRGB or packed RGBA16F extended linear sRGB.
// Half floats are little endian. Dimensions and serials are big endian.
// Native capture leaves the serial at zero. The sender assigns it on the wire.
func ParseColorHeader(data []byte) (format ColorFormat, serial uint32, valid bool) {
	if len(data) < ColorHeader {
		return
	}
	switch data[0] {
	case 1:
		format.Codec, format.PixelBytes = CodecRGB, 4
	case 2:
		format.Codec, format.PixelBytes = CodecHDR, 8
	default:
		return
	}
	format.Width = int(binary.BigEndian.Uint16(data[1:3]))
	format.Height = int(binary.BigEndian.Uint16(data[3:5]))
	serial = binary.BigEndian.Uint32(data[5:9])
	maxDimension, maxPixels := 2560, ColorRGBMaxPixels
	if format.Codec == CodecHDR {
		maxDimension, maxPixels = 1920, ColorHDRMaxPixels
	}
	valid = format.Width >= 2 && format.Height >= 2 &&
		format.Width <= maxDimension && format.Height <= maxDimension &&
		format.Width*format.Height <= maxPixels
	return
}

func ParseColorPixels(data []byte) (format ColorFormat, serial uint32, valid bool) {
	format, serial, valid = ParseColorHeader(data)
	return format, serial, valid && len(data) == ColorHeader+format.Width*format.Height*format.PixelBytes
}

var ErrColorFrame = errors.New("invalid color frame")

// EncodeColor compresses a complete picture or the XOR against the last
// acknowledged picture. It has no reference other than the named serial.
func EncodeColor(raw, base []byte, serial uint32) ([]byte, error) {
	format, _, ok := ParseColorPixels(raw)
	if !ok || serial == 0 {
		return nil, ErrColorFrame
	}
	var wire bytes.Buffer
	wire.Write(raw[:ColorHeader])
	binary.BigEndian.PutUint32(wire.Bytes()[5:], serial)
	var reference [4]byte
	pixels := raw[ColorHeader:]
	if len(base) == len(raw) {
		if previous, previousSerial, ok := ParseColorPixels(base); ok && previous == format && previousSerial != 0 {
			if bytes.Equal(raw[ColorHeader:], base[ColorHeader:]) {
				return nil, nil
			}
			binary.BigEndian.PutUint32(reference[:], previousSerial)
			difference := make([]byte, len(pixels))
			for i, component := range pixels {
				difference[i] = component ^ base[ColorHeader+i]
			}
			pixels = difference
		}
	}
	wire.Write(reference[:])
	zip, err := zlib.NewWriterLevel(&wire, zlib.BestSpeed)
	if err != nil {
		return nil, err
	}
	if _, err = zip.Write(pixels); err != nil {
		return nil, err
	}
	if err = zip.Close(); err != nil {
		return nil, err
	}
	return wire.Bytes(), nil
}

func DecodeColor(wire, base []byte) ([]byte, error) {
	format, serial, ok := ParseColorHeader(wire)
	if !ok || serial == 0 || len(wire) <= ColorHeader+4 || len(wire) > ColorWireMax {
		return nil, ErrColorFrame
	}
	reference := binary.BigEndian.Uint32(wire[ColorHeader:])
	if reference != 0 {
		previous, previousSerial, ok := ParseColorPixels(base)
		if !ok || previous != format || previousSerial != reference {
			return nil, ErrColorFrame
		}
	}
	compressed := bytes.NewReader(wire[ColorHeader+4:])
	zip, err := zlib.NewReader(compressed)
	if err != nil {
		return nil, ErrColorFrame
	}
	defer zip.Close()
	raw := make([]byte, ColorHeader+format.Width*format.Height*format.PixelBytes)
	copy(raw, wire[:ColorHeader])
	if _, err := io.ReadFull(zip, raw[ColorHeader:]); err != nil {
		return nil, ErrColorFrame
	}
	var extra [1]byte
	if n, err := zip.Read(extra[:]); n != 0 || err != io.EOF || compressed.Len() != 0 {
		return nil, ErrColorFrame
	}
	if reference != 0 {
		for i := ColorHeader; i < len(raw); i++ {
			raw[i] ^= base[i]
		}
	}
	return raw, nil
}

// ColorReceiver reassembles one fully bounded message from an ordered
// data channel. The envelope gives the frame serial and payload size.
// A display transaction can append its ID to the 8-byte envelope.
type ColorReceiver struct {
	serial  uint32
	payload []byte
	display string
}

func (r *ColorReceiver) Receive(chunk []byte) (wire []byte, serial uint32, display string, valid bool) {
	if r.payload == nil {
		if len(chunk) < 8 {
			return nil, 0, "", false
		}
		r.serial = binary.BigEndian.Uint32(chunk)
		size := binary.BigEndian.Uint32(chunk[4:])
		r.display = string(chunk[8:])
		if r.serial == 0 || size <= ColorHeader+4 || size > ColorWireMax ||
			(r.display != "" && !ValidDisplayID(r.display)) {
			return nil, 0, "", false
		}
		r.payload = make([]byte, 0, size)
		return nil, 0, "", true
	}
	if len(chunk) == 0 || len(chunk) > ColorChunk || len(chunk) > cap(r.payload)-len(r.payload) {
		r.payload = nil
		return nil, 0, "", false
	}
	r.payload = append(r.payload, chunk...)
	if len(r.payload) != cap(r.payload) {
		return nil, 0, "", true
	}
	wire, r.payload = r.payload, nil
	return wire, r.serial, r.display, r.display == "" || binary.BigEndian.Uint32(wire[ColorHeader:]) == 0
}

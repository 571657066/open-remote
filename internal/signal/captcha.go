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

package signal

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"image"
	"image/color"
	"image/png"
	"math"
	"regexp"
	"strings"
	"sync"
	"time"
)

const (
	// 32 unambiguous characters (omits 0/O, 1/I/L) so random byte & 31 is unbiased.
	captchaAlphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
	captchaLength   = 4
	captchaTTL      = 5 * time.Minute
	maxCaptchas     = 2048
	captchaWidth    = 148
	captchaHeight   = 48
)

var captchaIDRule = regexp.MustCompile(`^[0-9a-f]{32}$`)

type captchaChallenge struct {
	ID      string `json:"id"`
	Image   string `json:"image"`
	Expires int64  `json:"expires"`
}

type captchaEntry struct {
	codeHash [sha256.Size]byte
	expires  time.Time
}

type captchaStore struct {
	mu      sync.Mutex
	entries map[string]captchaEntry
}

func newCaptchaStore() *captchaStore {
	return &captchaStore{entries: make(map[string]captchaEntry)}
}

func (s *captchaStore) create(now time.Time) (captchaChallenge, string, error) {
	id, err := randomHex(16)
	if err != nil {
		return captchaChallenge{}, "", err
	}
	var raw [captchaLength]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return captchaChallenge{}, "", err
	}
	chars := make([]byte, captchaLength)
	for i, b := range raw {
		chars[i] = captchaAlphabet[b&31]
	}
	code := string(chars)
	pngBytes, err := renderCaptchaPNG(code)
	if err != nil {
		return captchaChallenge{}, "", err
	}
	expires := now.Add(captchaTTL)
	entry := captchaEntry{
		codeHash: sha256.Sum256([]byte(code)),
		expires:  expires,
	}
	s.mu.Lock()
	for k, v := range s.entries {
		if !now.Before(v.expires) {
			delete(s.entries, k)
		}
	}
	if len(s.entries) >= maxCaptchas {
		s.mu.Unlock()
		return captchaChallenge{}, "", errors.New("captcha capacity reached")
	}
	s.entries[id] = entry
	s.mu.Unlock()
	return captchaChallenge{
		ID:      id,
		Image:   base64.StdEncoding.EncodeToString(pngBytes),
		Expires: expires.Unix(),
	}, code, nil
}

// verify checks the captcha answer and always consumes the challenge so a
// single captcha ID cannot be brute-forced across multiple guesses.
func (s *captchaStore) verify(id, answer string, now time.Time) bool {
	if !captchaIDRule.MatchString(id) {
		return false
	}
	s.mu.Lock()
	entry, ok := s.entries[id]
	if ok {
		delete(s.entries, id)
	}
	s.mu.Unlock()
	if !ok || !now.Before(entry.expires) {
		return false
	}
	normalized := strings.ToUpper(strings.TrimSpace(answer))
	if len(normalized) != captchaLength {
		return false
	}
	digest := sha256.Sum256([]byte(normalized))
	return subtle.ConstantTimeCompare(entry.codeHash[:], digest[:]) == 1
}

type cryptoRNG struct{}

func (cryptoRNG) float() float64 {
	var b [8]byte
	_, _ = rand.Read(b[:])
	// 53 bits of precision in [0, 1).
	v := binary.LittleEndian.Uint64(b[:]) >> 11
	return float64(v) / (1 << 53)
}

func (r cryptoRNG) rangeFloat(lo, hi float64) float64 {
	return lo + r.float()*(hi-lo)
}

func (r cryptoRNG) intn(n int) int {
	if n <= 1 {
		return 0
	}
	return int(r.float() * float64(n))
}

func renderCaptchaPNG(code string) ([]byte, error) {
	rng := cryptoRNG{}
	img := image.NewRGBA(image.Rect(0, 0, captchaWidth, captchaHeight))

	// Soft cool-neutral gradient background.
	bgLeft := [3]float64{242 + rng.rangeFloat(-4, 4), 245 + rng.rangeFloat(-4, 4), 251 + rng.rangeFloat(-3, 3)}
	bgRight := [3]float64{232 + rng.rangeFloat(-4, 4), 238 + rng.rangeFloat(-4, 4), 248 + rng.rangeFloat(-3, 3)}
	for y := 0; y < captchaHeight; y++ {
		for x := 0; x < captchaWidth; x++ {
			t := float64(x) / float64(captchaWidth-1)
			img.SetRGBA(x, y, color.RGBA{
				R: clampByte(bgLeft[0]*(1-t) + bgRight[0]*t),
				G: clampByte(bgLeft[1]*(1-t) + bgRight[1]*t),
				B: clampByte(bgLeft[2]*(1-t) + bgRight[2]*t),
				A: 255,
			})
		}
	}

	// Background interference arcs.
	for i := 0; i < 3; i++ {
		lineColor := color.RGBA{
			R: uint8(160 + rng.intn(45)),
			G: uint8(170 + rng.intn(45)),
			B: uint8(185 + rng.intn(45)),
			A: 255,
		}
		y0 := rng.rangeFloat(8, captchaHeight-8)
		amp := rng.rangeFloat(4, 10)
		freq := rng.rangeFloat(0.03, 0.065)
		phase := rng.rangeFloat(0, 2*math.Pi)
		for x := 0; x < captchaWidth; x++ {
			y := int(math.Round(y0 + amp*math.Sin(freq*float64(x)+phase)))
			blendPixel(img, x, y, lineColor, 0.55)
			blendPixel(img, x, y+1, lineColor, 0.35)
		}
	}

	// Draw characters onto a temporary mask, then apply gentle wave distortion.
	palette := []color.RGBA{
		{R: 26, G: 76, B: 176, A: 255},
		{R: 30, G: 96, B: 145, A: 255},
		{R: 72, G: 61, B: 168, A: 255},
		{R: 20, G: 112, B: 112, A: 255},
		{R: 138, G: 46, B: 118, A: 255},
	}

	layer := image.NewRGBA(image.Rect(0, 0, captchaWidth, captchaHeight))
	slotW := float64(captchaWidth-16) / float64(len(code))
	for i := 0; i < len(code); i++ {
		glyph, ok := captchaGlyphs[code[i]]
		if !ok {
			continue
		}
		cx := 8.0 + slotW*(float64(i)+0.5) + rng.rangeFloat(-2.5, 2.5)
		cy := float64(captchaHeight)/2.0 + rng.rangeFloat(-3.0, 3.0)
		scale := rng.rangeFloat(3.0, 3.5)
		angle := rng.rangeFloat(-0.26, 0.26)
		col := palette[rng.intn(len(palette))]
		drawGlyph(layer, glyph, cx, cy, scale, angle, col)
	}

	// Apply mild sinusoidal warp when compositing characters onto background.
	ampX := rng.rangeFloat(1.2, 2.4)
	freqX := rng.rangeFloat(0.08, 0.14)
	phaseX := rng.rangeFloat(0, 2*math.Pi)
	ampY := rng.rangeFloat(1.0, 2.2)
	freqY := rng.rangeFloat(0.05, 0.09)
	phaseY := rng.rangeFloat(0, 2*math.Pi)
	for y := 0; y < captchaHeight; y++ {
		for x := 0; x < captchaWidth; x++ {
			sx := int(math.Round(float64(x) + ampX*math.Sin(freqX*float64(y)+phaseX)))
			sy := int(math.Round(float64(y) + ampY*math.Sin(freqY*float64(x)+phaseY)))
			if sx < 0 || sx >= captchaWidth || sy < 0 || sy >= captchaHeight {
				continue
			}
			c := layer.RGBAAt(sx, sy)
			if c.A > 0 {
				blendPixel(img, x, y, c, float64(c.A)/255.0)
			}
		}
	}

	// Foreground thin curve + light noise dots.
	fgLine := color.RGBA{
		R: uint8(110 + rng.intn(60)),
		G: uint8(120 + rng.intn(60)),
		B: uint8(145 + rng.intn(60)),
		A: 255,
	}
	yStart := rng.rangeFloat(10, captchaHeight-10)
	yEnd := rng.rangeFloat(10, captchaHeight-10)
	bend := rng.rangeFloat(-8, 8)
	for x := 4; x < captchaWidth-4; x++ {
		t := float64(x-4) / float64(captchaWidth-8)
		y := int(math.Round(yStart*(1-t) + yEnd*t + bend*math.Sin(math.Pi*t)))
		blendPixel(img, x, y, fgLine, 0.45)
	}
	for i := 0; i < 55; i++ {
		x := rng.intn(captchaWidth)
		y := rng.intn(captchaHeight)
		dot := color.RGBA{
			R: uint8(120 + rng.intn(85)),
			G: uint8(130 + rng.intn(85)),
			B: uint8(150 + rng.intn(85)),
			A: 255,
		}
		blendPixel(img, x, y, dot, 0.45)
	}

	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

func drawGlyph(dst *image.RGBA, glyph [7]uint8, cx, cy, scale, angle float64, col color.RGBA) {
	cosA, sinA := math.Cos(angle), math.Sin(angle)
	// Inverse-map destination pixels around the glyph bounding box so rotation
	// has no holes or jagged gaps.
	halfW := 2.5 * scale
	halfH := 3.5 * scale
	radius := int(math.Ceil(math.Hypot(halfW, halfH))) + 2
	minX := max(0, int(math.Floor(cx))-radius)
	maxX := min(dst.Bounds().Dx()-1, int(math.Ceil(cx))+radius)
	minY := max(0, int(math.Floor(cy))-radius)
	maxY := min(dst.Bounds().Dy()-1, int(math.Ceil(cy))+radius)

	for y := minY; y <= maxY; y++ {
		for x := minX; x <= maxX; x++ {
			dx := float64(x) - cx
			dy := float64(y) - cy
			// Rotate inversely into glyph space.
			gx := (dx*cosA+dy*sinA)/scale + 2.5
			gy := (-dx*sinA+dy*cosA)/scale + 3.5
			ix := int(math.Floor(gx))
			iy := int(math.Floor(gy))
			if ix < 0 || ix >= 5 || iy < 0 || iy >= 7 {
				continue
			}
			if (glyph[iy] & (1 << uint(4-ix))) != 0 {
				dst.SetRGBA(x, y, col)
			}
		}
	}
}

func blendPixel(img *image.RGBA, x, y int, src color.RGBA, alpha float64) {
	if x < 0 || x >= img.Bounds().Dx() || y < 0 || y >= img.Bounds().Dy() {
		return
	}
	dst := img.RGBAAt(x, y)
	inv := 1.0 - alpha
	img.SetRGBA(x, y, color.RGBA{
		R: clampByte(float64(src.R)*alpha + float64(dst.R)*inv),
		G: clampByte(float64(src.G)*alpha + float64(dst.G)*inv),
		B: clampByte(float64(src.B)*alpha + float64(dst.B)*inv),
		A: 255,
	})
}

func clampByte(v float64) uint8 {
	if v < 0 {
		return 0
	}
	if v > 255 {
		return 255
	}
	return uint8(math.Round(v))
}

// 5x7 pixel font for captchaAlphabet (bit 4 is leftmost column, bit 0 rightmost).
var captchaGlyphs = map[byte][7]uint8{
	'2': {0b01110, 0b10001, 0b00001, 0b00110, 0b01000, 0b10000, 0b11111},
	'3': {0b11110, 0b00001, 0b00001, 0b01110, 0b00001, 0b00001, 0b11110},
	'4': {0b00010, 0b00110, 0b01010, 0b10010, 0b11111, 0b00010, 0b00010},
	'5': {0b11111, 0b10000, 0b11110, 0b00001, 0b00001, 0b10001, 0b01110},
	'6': {0b00110, 0b01000, 0b10000, 0b11110, 0b10001, 0b10001, 0b01110},
	'7': {0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b01000, 0b01000},
	'8': {0b01110, 0b10001, 0b10001, 0b01110, 0b10001, 0b10001, 0b01110},
	'9': {0b01110, 0b10001, 0b10001, 0b01111, 0b00001, 0b00010, 0b01100},
	'A': {0b01110, 0b10001, 0b10001, 0b11111, 0b10001, 0b10001, 0b10001},
	'B': {0b11110, 0b10001, 0b10001, 0b11110, 0b10001, 0b10001, 0b11110},
	'C': {0b01110, 0b10001, 0b10000, 0b10000, 0b10000, 0b10001, 0b01110},
	'D': {0b11100, 0b10010, 0b10001, 0b10001, 0b10001, 0b10010, 0b11100},
	'E': {0b11111, 0b10000, 0b10000, 0b11110, 0b10000, 0b10000, 0b11111},
	'F': {0b11111, 0b10000, 0b10000, 0b11110, 0b10000, 0b10000, 0b10000},
	'G': {0b01110, 0b10001, 0b10000, 0b10111, 0b10001, 0b10001, 0b01111},
	'H': {0b10001, 0b10001, 0b10001, 0b11111, 0b10001, 0b10001, 0b10001},
	'J': {0b00111, 0b00010, 0b00010, 0b00010, 0b10010, 0b10010, 0b01100},
	'K': {0b10001, 0b10010, 0b10100, 0b11000, 0b10100, 0b10010, 0b10001},
	'M': {0b10001, 0b11011, 0b10101, 0b10101, 0b10001, 0b10001, 0b10001},
	'N': {0b10001, 0b11001, 0b10101, 0b10011, 0b10001, 0b10001, 0b10001},
	'P': {0b11110, 0b10001, 0b10001, 0b11110, 0b10000, 0b10000, 0b10000},
	'Q': {0b01110, 0b10001, 0b10001, 0b10001, 0b10101, 0b10010, 0b01101},
	'R': {0b11110, 0b10001, 0b10001, 0b11110, 0b10100, 0b10010, 0b10001},
	'S': {0b01111, 0b10000, 0b10000, 0b01110, 0b00001, 0b00001, 0b11110},
	'T': {0b11111, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100},
	'U': {0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b01110},
	'V': {0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b01010, 0b00100},
	'W': {0b10001, 0b10001, 0b10001, 0b10101, 0b10101, 0b11011, 0b10001},
	'X': {0b10001, 0b10001, 0b01010, 0b00100, 0b01010, 0b10001, 0b10001},
	'Y': {0b10001, 0b10001, 0b01010, 0b00100, 0b00100, 0b00100, 0b00100},
	'Z': {0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b10000, 0b11111},
}

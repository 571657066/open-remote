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

package terminal

import (
	"bytes"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
)

const (
	maxSnapshotBytes = 24 << 10
	maxCellTextBytes = 32
)

const (
	attrBold uint8 = 1 << iota
	attrDim
	attrItalic
	attrUnderline
	attrInverse
	attrStrike
)

type colorKind uint8

const (
	colorDefault colorKind = iota
	colorIndex
	colorRGB
)

type termColor struct {
	kind    colorKind
	r, g, b uint8
}

type cellStyle struct {
	fg, bg termColor
	attrs  uint8
}

type termCell struct {
	text  string
	width uint8 // 1=narrow, 2=wide lead, 0=wide continuation
	style cellStyle
}

type screenBuf struct {
	cols, rows     int
	lines          [][]termCell
	wrapped        []bool
	cx, cy         int
	pendingWrap    bool
	scrollTop      int
	scrollBottom   int
	style          cellStyle
	savedCX        int
	savedCY        int
	savedWrap      bool
	savedStyle     cellStyle
	hasSavedCursor bool
}

func newScreenBuf(cols, rows int) screenBuf {
	if cols < 2 {
		cols = 2
	}
	if rows < 1 {
		rows = 1
	}
	b := screenBuf{
		cols:         cols,
		rows:         rows,
		lines:        make([][]termCell, rows),
		wrapped:      make([]bool, rows),
		scrollTop:    0,
		scrollBottom: rows - 1,
	}
	for y := range rows {
		b.lines[y] = makeBlankLine(cols, cellStyle{})
	}
	return b
}

func makeBlankLine(cols int, style cellStyle) []termCell {
	line := make([]termCell, cols)
	for x := range cols {
		line[x] = termCell{width: 1, style: style}
	}
	return line
}

func (b *screenBuf) reset() {
	b.style = cellStyle{}
	b.cx, b.cy = 0, 0
	b.pendingWrap = false
	b.scrollTop = 0
	b.scrollBottom = b.rows - 1
	b.hasSavedCursor = false
	for y := range b.rows {
		b.lines[y] = makeBlankLine(b.cols, cellStyle{})
		b.wrapped[y] = false
	}
}

func (b *screenBuf) resize(cols, rows int) {
	if cols < 2 {
		cols = 2
	}
	if rows < 1 {
		rows = 1
	}
	if cols == b.cols && rows == b.rows {
		return
	}
	// Preserve the bottom-most occupied rows when shrinking vertically so the
	// active prompt stays visible.
	startRow := 0
	if rows < b.rows {
		lastUsed := b.cy
		for y := b.rows - 1; y > lastUsed; y-- {
			if !lineIsEmpty(b.lines[y]) {
				lastUsed = y
				break
			}
		}
		if lastUsed >= rows {
			startRow = lastUsed - rows + 1
		}
	}
	nextLines := make([][]termCell, rows)
	nextWrapped := make([]bool, rows)
	for y := range rows {
		nextLines[y] = makeBlankLine(cols, cellStyle{})
		srcY := startRow + y
		if srcY >= 0 && srcY < b.rows {
			copyCols := min(cols, b.cols)
			copy(nextLines[y][:copyCols], b.lines[srcY][:copyCols])
			// Do not leave a dangling lead half of a wide character at the edge.
			if copyCols > 0 && nextLines[y][copyCols-1].width == 2 {
				nextLines[y][copyCols-1] = termCell{width: 1, style: nextLines[y][copyCols-1].style}
			}
			nextWrapped[y] = b.wrapped[srcY] && cols == b.cols
		}
	}
	b.cols, b.rows = cols, rows
	b.lines = nextLines
	b.wrapped = nextWrapped
	b.cy = clampInt(b.cy-startRow, 0, rows-1)
	b.cx = clampInt(b.cx, 0, cols-1)
	b.pendingWrap = false
	b.scrollTop = 0
	b.scrollBottom = rows - 1
}

func (b *screenBuf) clearCell(y, x int, style cellStyle) {
	if y < 0 || y >= b.rows || x < 0 || x >= b.cols {
		return
	}
	c := b.lines[y][x]
	if c.width == 2 && x+1 < b.cols {
		b.lines[y][x+1] = termCell{width: 1, style: style}
	} else if c.width == 0 && x > 0 {
		b.lines[y][x-1] = termCell{width: 1, style: style}
	}
	b.lines[y][x] = termCell{width: 1, style: style}
}

func (b *screenBuf) scrollUp(top, bottom, n int) {
	if top < 0 {
		top = 0
	}
	if bottom >= b.rows {
		bottom = b.rows - 1
	}
	if top > bottom || n <= 0 {
		return
	}
	height := bottom - top + 1
	if n >= height {
		for y := top; y <= bottom; y++ {
			b.lines[y] = makeBlankLine(b.cols, b.style)
			b.wrapped[y] = false
		}
		return
	}
	copy(b.lines[top:bottom-n+1], b.lines[top+n:bottom+1])
	copy(b.wrapped[top:bottom-n+1], b.wrapped[top+n:bottom+1])
	for y := bottom - n + 1; y <= bottom; y++ {
		b.lines[y] = makeBlankLine(b.cols, b.style)
		b.wrapped[y] = false
	}
}

func (b *screenBuf) scrollDown(top, bottom, n int) {
	if top < 0 {
		top = 0
	}
	if bottom >= b.rows {
		bottom = b.rows - 1
	}
	if top > bottom || n <= 0 {
		return
	}
	height := bottom - top + 1
	if n >= height {
		for y := top; y <= bottom; y++ {
			b.lines[y] = makeBlankLine(b.cols, b.style)
			b.wrapped[y] = false
		}
		return
	}
	copy(b.lines[top+n:bottom+1], b.lines[top:bottom-n+1])
	copy(b.wrapped[top+n:bottom+1], b.wrapped[top:bottom-n+1])
	for y := top; y < top+n; y++ {
		b.lines[y] = makeBlankLine(b.cols, b.style)
		b.wrapped[y] = false
	}
}

func (b *screenBuf) lineFeed() {
	b.pendingWrap = false
	if b.cy == b.scrollBottom {
		b.scrollUp(b.scrollTop, b.scrollBottom, 1)
	} else if b.cy < b.rows-1 {
		b.cy++
	}
}

func (b *screenBuf) reverseIndex() {
	b.pendingWrap = false
	if b.cy == b.scrollTop {
		b.scrollDown(b.scrollTop, b.scrollBottom, 1)
	} else if b.cy > 0 {
		b.cy--
	}
}

func (b *screenBuf) saveCursor() {
	b.savedCX = b.cx
	b.savedCY = b.cy
	b.savedWrap = b.pendingWrap
	b.savedStyle = b.style
	b.hasSavedCursor = true
}

func (b *screenBuf) restoreCursor() {
	if !b.hasSavedCursor {
		return
	}
	b.cx = clampInt(b.savedCX, 0, b.cols-1)
	b.cy = clampInt(b.savedCY, 0, b.rows-1)
	b.pendingWrap = b.savedWrap
	b.style = b.savedStyle
}

type parseState uint8

const (
	stateGround parseState = iota
	stateEsc
	stateEscCharset
	stateCSI
	stateOSC
	stateOSCEsc
	stateDCS
	stateDCSEsc
)

// termScreen tracks the live visible terminal state so newly attaching viewers
// receive a single current-screen snapshot instead of replaying megabytes of
// old byte history.
type termScreen struct {
	main           screenBuf
	alt            screenBuf
	useAlt         bool
	hasOutput      bool
	autoWrap       bool
	cursorHidden   bool
	appCursor      bool
	bracketedPaste bool
	mouseMode      int
	mouseSGR       bool

	state   parseState
	csiBuf  bytes.Buffer
	utf8Buf [4]byte
	utf8Len int
}

func newTermScreen(cols, rows int) *termScreen {
	return &termScreen{
		main:     newScreenBuf(cols, rows),
		alt:      newScreenBuf(cols, rows),
		autoWrap: true,
	}
}

func (t *termScreen) active() *screenBuf {
	if t.useAlt {
		return &t.alt
	}
	return &t.main
}

func (t *termScreen) Resize(cols, rows int) {
	t.main.resize(cols, rows)
	t.alt.resize(cols, rows)
}

func (t *termScreen) Write(data []byte) {
	if len(data) == 0 {
		return
	}
	t.hasOutput = true
	for _, b := range data {
		t.feedByte(b)
	}
}

func (t *termScreen) feedByte(b byte) {
	// Flush incomplete UTF-8 sequence if a control byte interrupts it.
	if t.utf8Len > 0 && (b < 0x80 || b >= 0xc0) {
		t.utf8Len = 0
	}
	switch t.state {
	case stateOSC:
		if b == 0x07 {
			t.state = stateGround
		} else if b == 0x1b {
			t.state = stateOSCEsc
		}
		return
	case stateOSCEsc:
		if b == '\\' {
			t.state = stateGround
		} else {
			t.state = stateOSC
		}
		return
	case stateDCS:
		if b == 0x1b {
			t.state = stateDCSEsc
		}
		return
	case stateDCSEsc:
		if b == '\\' {
			t.state = stateGround
		} else {
			t.state = stateDCS
		}
		return
	case stateEscCharset:
		t.state = stateGround
		return
	case stateEsc:
		t.handleEsc(b)
		return
	case stateCSI:
		// Control bytes can execute inside CSI sequences.
		if b < 0x20 {
			t.handleControl(b)
			return
		}
		if b >= 0x40 && b <= 0x7e {
			seq := t.csiBuf.String()
			t.csiBuf.Reset()
			t.state = stateGround
			t.handleCSI(seq, b)
			return
		}
		if t.csiBuf.Len() < 128 {
			t.csiBuf.WriteByte(b)
		}
		return
	}

	// Ground state.
	if b < 0x20 || b == 0x7f {
		t.handleControl(b)
		return
	}
	if b < 0x80 {
		t.putRune(rune(b))
		return
	}
	t.utf8Buf[t.utf8Len] = b
	t.utf8Len++
	if utf8.FullRune(t.utf8Buf[:t.utf8Len]) {
		r, _ := utf8.DecodeRune(t.utf8Buf[:t.utf8Len])
		t.utf8Len = 0
		if r != utf8.RuneError {
			t.putRune(r)
		}
	} else if t.utf8Len == len(t.utf8Buf) {
		t.utf8Len = 0
	}
}

func (t *termScreen) handleControl(b byte) {
	cur := t.active()
	switch b {
	case 0x1b:
		t.state = stateEsc
	case '\r':
		cur.cx = 0
		cur.pendingWrap = false
	case '\n', '\v', '\f':
		cur.lineFeed()
	case '\b':
		if cur.pendingWrap {
			cur.pendingWrap = false
		} else if cur.cx > 0 {
			cur.cx--
		}
	case '\t':
		cur.pendingWrap = false
		next := (cur.cx/8 + 1) * 8
		if next >= cur.cols {
			next = cur.cols - 1
		}
		cur.cx = next
	}
}

func (t *termScreen) handleEsc(b byte) {
	cur := t.active()
	switch b {
	case '[':
		t.csiBuf.Reset()
		t.state = stateCSI
	case ']':
		t.state = stateOSC
	case 'P', '_', '^', 'X':
		t.state = stateDCS
	case '(', ')', '*', '+':
		t.state = stateEscCharset
	case '7':
		cur.saveCursor()
		t.state = stateGround
	case '8':
		cur.restoreCursor()
		t.state = stateGround
	case 'D':
		cur.lineFeed()
		t.state = stateGround
	case 'E':
		cur.cx = 0
		cur.lineFeed()
		t.state = stateGround
	case 'M':
		cur.reverseIndex()
		t.state = stateGround
	case 'c':
		t.fullReset()
		t.state = stateGround
	default:
		t.state = stateGround
	}
}

func (t *termScreen) fullReset() {
	t.main.reset()
	t.alt.reset()
	t.useAlt = false
	t.autoWrap = true
	t.cursorHidden = false
	t.appCursor = false
	t.bracketedPaste = false
	t.mouseMode = 0
	t.mouseSGR = false
}

func (t *termScreen) putRune(r rune) {
	cur := t.active()
	w := runeCellWidth(r)
	if w == 0 {
		// Attach combining marks / variation selectors to the previous cell.
		tx := cur.cx - 1
		if cur.pendingWrap {
			tx = cur.cols - 1
		}
		if tx < 0 || cur.cy < 0 || cur.cy >= cur.rows {
			return
		}
		if cur.lines[cur.cy][tx].width == 0 && tx > 0 {
			tx--
		}
		if len(cur.lines[cur.cy][tx].text)+utf8.RuneLen(r) <= maxCellTextBytes {
			cur.lines[cur.cy][tx].text += string(r)
		}
		return
	}

	if cur.pendingWrap {
		if t.autoWrap {
			cur.wrapped[cur.cy] = true
			cur.cx = 0
			cur.lineFeed()
		} else {
			cur.pendingWrap = false
		}
	}

	if w == 2 && cur.cx == cur.cols-1 {
		if t.autoWrap && cur.cols >= 2 {
			cur.clearCell(cur.cy, cur.cx, cur.style)
			cur.wrapped[cur.cy] = true
			cur.cx = 0
			cur.lineFeed()
		} else {
			w = 1
		}
	}

	cur.clearCell(cur.cy, cur.cx, cur.style)
	if w == 2 && cur.cx+1 < cur.cols {
		cur.clearCell(cur.cy, cur.cx+1, cur.style)
	}

	text := string(r)
	if r == ' ' {
		text = ""
	}
	cur.lines[cur.cy][cur.cx] = termCell{text: text, width: uint8(w), style: cur.style}
	if w == 2 && cur.cx+1 < cur.cols {
		cur.lines[cur.cy][cur.cx+1] = termCell{width: 0, style: cur.style}
	}

	if cur.cx+w >= cur.cols {
		cur.cx = cur.cols - 1
		cur.pendingWrap = t.autoWrap
	} else {
		cur.cx += w
		cur.pendingWrap = false
	}
}

func parseCSIParams(raw string) (prefix byte, params []int) {
	if len(raw) > 0 && (raw[0] == '?' || raw[0] == '>' || raw[0] == '=' || raw[0] == '!') {
		prefix = raw[0]
		raw = raw[1:]
	}
	// Strip intermediate bytes (0x20..0x2f) at the end of the sequence.
	for len(raw) > 0 && raw[len(raw)-1] >= 0x20 && raw[len(raw)-1] <= 0x2f {
		raw = raw[:len(raw)-1]
	}
	if raw == "" {
		return prefix, nil
	}
	parts := strings.Split(raw, ";")
	params = make([]int, len(parts))
	for i, part := range parts {
		if part == "" {
			continue
		}
		if colon := strings.IndexByte(part, ':'); colon >= 0 {
			part = part[:colon]
		}
		v, err := strconv.Atoi(part)
		if err == nil && v >= 0 {
			params[i] = v
		}
	}
	return prefix, params
}

func csiParam(params []int, idx, def int) int {
	if idx < len(params) && params[idx] > 0 {
		return params[idx]
	}
	return def
}

func (t *termScreen) handleCSI(raw string, final byte) {
	cur := t.active()
	prefix, params := parseCSIParams(raw)

	if prefix == '?' {
		if final == 'h' || final == 'l' {
			enable := final == 'h'
			for _, mode := range params {
				t.setPrivateMode(mode, enable)
			}
		}
		return
	}
	if prefix != 0 {
		return
	}

	switch final {
	case 'A': // CUU
		cur.pendingWrap = false
		cur.cy = max(0, cur.cy-csiParam(params, 0, 1))
	case 'B': // CUD
		cur.pendingWrap = false
		cur.cy = min(cur.rows-1, cur.cy+csiParam(params, 0, 1))
	case 'C': // CUF
		cur.pendingWrap = false
		cur.cx = min(cur.cols-1, cur.cx+csiParam(params, 0, 1))
	case 'D': // CUB
		cur.pendingWrap = false
		cur.cx = max(0, cur.cx-csiParam(params, 0, 1))
	case 'E': // CNL
		cur.pendingWrap = false
		cur.cx = 0
		cur.cy = min(cur.rows-1, cur.cy+csiParam(params, 0, 1))
	case 'F': // CPL
		cur.pendingWrap = false
		cur.cx = 0
		cur.cy = max(0, cur.cy-csiParam(params, 0, 1))
	case 'G', '`': // CHA
		cur.pendingWrap = false
		cur.cx = clampInt(csiParam(params, 0, 1)-1, 0, cur.cols-1)
	case 'd': // VPA
		cur.pendingWrap = false
		cur.cy = clampInt(csiParam(params, 0, 1)-1, 0, cur.rows-1)
	case 'H', 'f': // CUP / HVP
		cur.pendingWrap = false
		cur.cy = clampInt(csiParam(params, 0, 1)-1, 0, cur.rows-1)
		cur.cx = clampInt(csiParam(params, 1, 1)-1, 0, cur.cols-1)
	case 'J': // ED
		mode := 0
		if len(params) > 0 {
			mode = params[0]
		}
		switch mode {
		case 0:
			for x := cur.cx; x < cur.cols; x++ {
				cur.clearCell(cur.cy, x, cur.style)
			}
			cur.wrapped[cur.cy] = false
			for y := cur.cy + 1; y < cur.rows; y++ {
				cur.lines[y] = makeBlankLine(cur.cols, cur.style)
				cur.wrapped[y] = false
			}
		case 1:
			for y := range cur.cy {
				cur.lines[y] = makeBlankLine(cur.cols, cur.style)
				cur.wrapped[y] = false
			}
			for x := 0; x <= cur.cx && x < cur.cols; x++ {
				cur.clearCell(cur.cy, x, cur.style)
			}
		case 2, 3:
			for y := range cur.rows {
				cur.lines[y] = makeBlankLine(cur.cols, cur.style)
				cur.wrapped[y] = false
			}
		}
	case 'K': // EL
		mode := 0
		if len(params) > 0 {
			mode = params[0]
		}
		switch mode {
		case 0:
			for x := cur.cx; x < cur.cols; x++ {
				cur.clearCell(cur.cy, x, cur.style)
			}
			cur.wrapped[cur.cy] = false
		case 1:
			for x := 0; x <= cur.cx && x < cur.cols; x++ {
				cur.clearCell(cur.cy, x, cur.style)
			}
		case 2:
			cur.lines[cur.cy] = makeBlankLine(cur.cols, cur.style)
			cur.wrapped[cur.cy] = false
		}
	case 'X': // ECH
		n := csiParam(params, 0, 1)
		end := min(cur.cols, cur.cx+n)
		for x := cur.cx; x < end; x++ {
			cur.clearCell(cur.cy, x, cur.style)
		}
	case 'L': // IL
		if cur.cy >= cur.scrollTop && cur.cy <= cur.scrollBottom {
			cur.scrollDown(cur.cy, cur.scrollBottom, csiParam(params, 0, 1))
			cur.cx = 0
			cur.pendingWrap = false
		}
	case 'M': // DL
		if cur.cy >= cur.scrollTop && cur.cy <= cur.scrollBottom {
			cur.scrollUp(cur.cy, cur.scrollBottom, csiParam(params, 0, 1))
			cur.cx = 0
			cur.pendingWrap = false
		}
	case 'S': // SU
		cur.scrollUp(cur.scrollTop, cur.scrollBottom, csiParam(params, 0, 1))
	case 'T': // SD
		cur.scrollDown(cur.scrollTop, cur.scrollBottom, csiParam(params, 0, 1))
	case '@': // ICH
		n := csiParam(params, 0, 1)
		line := cur.lines[cur.cy]
		cur.clearCell(cur.cy, cur.cx, cur.style)
		if cur.cx+n < cur.cols {
			copy(line[cur.cx+n:], line[cur.cx:cur.cols-n])
		}
		for x := cur.cx; x < min(cur.cols, cur.cx+n); x++ {
			line[x] = termCell{width: 1, style: cur.style}
		}
		if cur.cols > 0 && line[cur.cols-1].width == 2 {
			line[cur.cols-1] = termCell{width: 1, style: cur.style}
		}
		cur.wrapped[cur.cy] = false
	case 'P': // DCH
		n := csiParam(params, 0, 1)
		line := cur.lines[cur.cy]
		cur.clearCell(cur.cy, cur.cx, cur.style)
		if cur.cx+n < cur.cols {
			copy(line[cur.cx:], line[cur.cx+n:])
			for x := cur.cols - n; x < cur.cols; x++ {
				line[x] = termCell{width: 1, style: cur.style}
			}
		} else {
			for x := cur.cx; x < cur.cols; x++ {
				line[x] = termCell{width: 1, style: cur.style}
			}
		}
		if cur.cx < cur.cols && line[cur.cx].width == 0 {
			line[cur.cx] = termCell{width: 1, style: cur.style}
		}
		cur.wrapped[cur.cy] = false
	case 'r': // DECSTBM
		top := csiParam(params, 0, 1) - 1
		bottom := csiParam(params, 1, cur.rows) - 1
		top = clampInt(top, 0, cur.rows-1)
		bottom = clampInt(bottom, 0, cur.rows-1)
		if top < bottom {
			cur.scrollTop = top
			cur.scrollBottom = bottom
		} else {
			cur.scrollTop = 0
			cur.scrollBottom = cur.rows - 1
		}
		cur.cx, cur.cy = 0, 0
		cur.pendingWrap = false
	case 's':
		cur.saveCursor()
	case 'u':
		cur.restoreCursor()
	case 'm':
		t.applySGR(raw)
	}
}

func (t *termScreen) setPrivateMode(mode int, enable bool) {
	switch mode {
	case 1:
		t.appCursor = enable
	case 7:
		t.autoWrap = enable
	case 25:
		t.cursorHidden = !enable
	case 47, 1047:
		if enable && !t.useAlt {
			t.useAlt = true
			t.alt.reset()
		} else if !enable && t.useAlt {
			t.useAlt = false
		}
	case 1049:
		if enable {
			if !t.useAlt {
				t.main.saveCursor()
				t.useAlt = true
			}
			t.alt.reset()
		} else if t.useAlt {
			t.useAlt = false
			t.main.restoreCursor()
		}
	case 1000, 1002, 1003:
		if enable {
			t.mouseMode = mode
		} else if t.mouseMode == mode {
			t.mouseMode = 0
		}
	case 1006:
		t.mouseSGR = enable
	case 2004:
		t.bracketedPaste = enable
	}
}

func (t *termScreen) applySGR(raw string) {
	cur := t.active()
	if raw == "" {
		cur.style = cellStyle{}
		return
	}
	parts := strings.Split(raw, ";")
	for i := 0; i < len(parts); i++ {
		part := parts[i]
		if strings.ContainsRune(part, ':') {
			sub := strings.Split(part, ":")
			code, _ := strconv.Atoi(sub[0])
			if (code == 38 || code == 48) && len(sub) >= 3 {
				color, ok := parseColonColor(sub[1:])
				if ok {
					if code == 38 {
						cur.style.fg = color
					} else {
						cur.style.bg = color
					}
				}
			}
			continue
		}
		code := 0
		if part != "" {
			v, err := strconv.Atoi(part)
			if err != nil {
				continue
			}
			code = v
		}
		switch {
		case code == 0:
			cur.style = cellStyle{}
		case code == 1:
			cur.style.attrs |= attrBold
		case code == 2:
			cur.style.attrs |= attrDim
		case code == 3:
			cur.style.attrs |= attrItalic
		case code == 4:
			cur.style.attrs |= attrUnderline
		case code == 7:
			cur.style.attrs |= attrInverse
		case code == 9:
			cur.style.attrs |= attrStrike
		case code == 22:
			cur.style.attrs &^= attrBold | attrDim
		case code == 23:
			cur.style.attrs &^= attrItalic
		case code == 24:
			cur.style.attrs &^= attrUnderline
		case code == 27:
			cur.style.attrs &^= attrInverse
		case code == 29:
			cur.style.attrs &^= attrStrike
		case code >= 30 && code <= 37:
			cur.style.fg = termColor{kind: colorIndex, r: uint8(code - 30)}
		case code == 39:
			cur.style.fg = termColor{}
		case code >= 40 && code <= 47:
			cur.style.bg = termColor{kind: colorIndex, r: uint8(code - 40)}
		case code == 49:
			cur.style.bg = termColor{}
		case code >= 90 && code <= 97:
			cur.style.fg = termColor{kind: colorIndex, r: uint8(code - 90 + 8)}
		case code >= 100 && code <= 107:
			cur.style.bg = termColor{kind: colorIndex, r: uint8(code - 100 + 8)}
		case code == 38 || code == 48:
			if i+1 >= len(parts) {
				continue
			}
			mode, _ := strconv.Atoi(parts[i+1])
			if mode == 5 && i+2 < len(parts) {
				idx, _ := strconv.Atoi(parts[i+2])
				c := termColor{kind: colorIndex, r: uint8(clampInt(idx, 0, 255))}
				if code == 38 {
					cur.style.fg = c
				} else {
					cur.style.bg = c
				}
				i += 2
			} else if mode == 2 && i+4 < len(parts) {
				r, _ := strconv.Atoi(parts[i+2])
				g, _ := strconv.Atoi(parts[i+3])
				b, _ := strconv.Atoi(parts[i+4])
				c := termColor{kind: colorRGB, r: uint8(clampInt(r, 0, 255)), g: uint8(clampInt(g, 0, 255)), b: uint8(clampInt(b, 0, 255))}
				if code == 38 {
					cur.style.fg = c
				} else {
					cur.style.bg = c
				}
				i += 4
			}
		}
	}
}

func parseColonColor(sub []string) (termColor, bool) {
	mode, _ := strconv.Atoi(sub[0])
	if mode == 5 && len(sub) >= 2 {
		idx, _ := strconv.Atoi(sub[1])
		return termColor{kind: colorIndex, r: uint8(clampInt(idx, 0, 255))}, true
	}
	if mode == 2 {
		// Supports both 38:2:r:g:b and ISO 8613-6 38:2:cs:r:g:b.
		off := 1
		if len(sub) >= 5 {
			off = 2
		}
		if len(sub) >= off+3 {
			r, _ := strconv.Atoi(sub[off])
			g, _ := strconv.Atoi(sub[off+1])
			b, _ := strconv.Atoi(sub[off+2])
			return termColor{kind: colorRGB, r: uint8(clampInt(r, 0, 255)), g: uint8(clampInt(g, 0, 255)), b: uint8(clampInt(b, 0, 255))}, true
		}
	}
	return termColor{}, false
}

// Snapshot serializes only the currently visible screen state, cursor, and
// active terminal modes so a newly attaching viewer lands directly on the
// current screen without replaying past output.
func (t *termScreen) Snapshot() []byte {
	if !t.hasOutput {
		return nil
	}
	full := t.serialize(true, maxSnapshotBytes)
	if len(full) <= maxSnapshotBytes {
		return full
	}
	return t.serialize(false, maxSnapshotBytes)
}

func (t *termScreen) serialize(withStyles bool, maxBytes int) []byte {
	cur := t.active()
	var trailer bytes.Buffer
	if withStyles {
		writeStyle(&trailer, cur.style)
	} else {
		trailer.WriteString("\x1b[0m")
	}
	if cur.scrollTop != 0 || cur.scrollBottom != cur.rows-1 {
		trailer.WriteString("\x1b[")
		trailer.WriteString(strconv.Itoa(cur.scrollTop + 1))
		trailer.WriteByte(';')
		trailer.WriteString(strconv.Itoa(cur.scrollBottom + 1))
		trailer.WriteByte('r')
	}
	trailer.WriteString("\x1b[")
	trailer.WriteString(strconv.Itoa(cur.cy + 1))
	trailer.WriteByte(';')
	trailer.WriteString(strconv.Itoa(cur.cx + 1))
	trailer.WriteByte('H')
	if !t.autoWrap {
		trailer.WriteString("\x1b[?7l")
	}
	if t.appCursor {
		trailer.WriteString("\x1b[?1h")
	}
	if t.bracketedPaste {
		trailer.WriteString("\x1b[?2004h")
	}
	if t.mouseMode != 0 {
		trailer.WriteString("\x1b[?")
		trailer.WriteString(strconv.Itoa(t.mouseMode))
		trailer.WriteByte('h')
	}
	if t.mouseSGR {
		trailer.WriteString("\x1b[?1006h")
	}
	if t.cursorHidden {
		trailer.WriteString("\x1b[?25l")
	}

	var out bytes.Buffer
	out.Grow(2048)

	if t.useAlt {
		out.WriteString("\x1b[?1049h")
	}
	out.WriteString("\x1b[0m\x1b[H\x1b[2J")

	lastRow := cur.cy
	for y := cur.rows - 1; y > lastRow; y-- {
		if !lineIsEmpty(cur.lines[y]) {
			lastRow = y
			break
		}
	}

	bodyBudget := max(0, maxBytes-trailer.Len())
	var emitted cellStyle
	for y := 0; y <= lastRow; y++ {
		line := cur.lines[y]
		softWrapNext := y < lastRow && cur.wrapped[y] && !lineIsEmpty(cur.lines[y+1])
		limit := len(line)
		if !softWrapNext {
			for limit > 0 && cellIsBlankDefault(line[limit-1]) {
				limit--
			}
		}
		var row bytes.Buffer
		rowStyle := emitted
		for x := 0; x < limit; x++ {
			c := line[x]
			if c.width == 0 {
				continue
			}
			if withStyles && c.style != rowStyle {
				writeStyle(&row, c.style)
				rowStyle = c.style
			}
			if c.text == "" {
				row.WriteByte(' ')
			} else {
				row.WriteString(c.text)
			}
		}
		if y < lastRow {
			if withStyles && rowStyle != (cellStyle{}) {
				row.WriteString("\x1b[0m")
				rowStyle = cellStyle{}
			}
			if !softWrapNext {
				row.WriteString("\r\n")
			}
		}
		if !withStyles && out.Len()+row.Len() > bodyBudget {
			break
		}
		out.Write(row.Bytes())
		emitted = rowStyle
		if withStyles && out.Len()+trailer.Len() > maxBytes {
			// Signal caller to retry without per-cell SGR.
			out.Write(trailer.Bytes())
			return out.Bytes()
		}
	}

	out.Write(trailer.Bytes())
	return out.Bytes()
}

func writeStyle(out *bytes.Buffer, s cellStyle) {
	if s == (cellStyle{}) {
		out.WriteString("\x1b[0m")
		return
	}
	out.WriteString("\x1b[0")
	if s.attrs&attrBold != 0 {
		out.WriteString(";1")
	}
	if s.attrs&attrDim != 0 {
		out.WriteString(";2")
	}
	if s.attrs&attrItalic != 0 {
		out.WriteString(";3")
	}
	if s.attrs&attrUnderline != 0 {
		out.WriteString(";4")
	}
	if s.attrs&attrInverse != 0 {
		out.WriteString(";7")
	}
	if s.attrs&attrStrike != 0 {
		out.WriteString(";9")
	}
	writeColor(out, s.fg, false)
	writeColor(out, s.bg, true)
	out.WriteByte('m')
}

func writeColor(out *bytes.Buffer, c termColor, bg bool) {
	switch c.kind {
	case colorIndex:
		if c.r < 8 {
			base := 30
			if bg {
				base = 40
			}
			out.WriteByte(';')
			out.WriteString(strconv.Itoa(base + int(c.r)))
		} else if c.r < 16 {
			base := 90
			if bg {
				base = 100
			}
			out.WriteByte(';')
			out.WriteString(strconv.Itoa(base + int(c.r-8)))
		} else {
			if bg {
				out.WriteString(";48;5;")
			} else {
				out.WriteString(";38;5;")
			}
			out.WriteString(strconv.Itoa(int(c.r)))
		}
	case colorRGB:
		if bg {
			out.WriteString(";48;2;")
		} else {
			out.WriteString(";38;2;")
		}
		out.WriteString(strconv.Itoa(int(c.r)))
		out.WriteByte(';')
		out.WriteString(strconv.Itoa(int(c.g)))
		out.WriteByte(';')
		out.WriteString(strconv.Itoa(int(c.b)))
	}
}

func cellIsBlankDefault(c termCell) bool {
	return c.width == 1 && c.text == "" && c.style.bg.kind == colorDefault && c.style.attrs&attrInverse == 0
}

func lineIsEmpty(line []termCell) bool {
	for _, c := range line {
		if !cellIsBlankDefault(c) {
			return false
		}
	}
	return true
}

func clampInt(v, lo, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func runeCellWidth(r rune) int {
	if r < 0x20 || (r >= 0x7f && r < 0xa0) {
		return 0
	}
	if r == 0x200d || (r >= 0xfe00 && r <= 0xfe0f) || (r >= 0xe0100 && r <= 0xe01ef) {
		return 0
	}
	if unicode.Is(unicode.Mn, r) || unicode.Is(unicode.Me, r) {
		return 0
	}
	if isEastAsianWide(r) {
		return 2
	}
	return 1
}

func isEastAsianWide(r rune) bool {
	switch {
	case r >= 0x1100 && r <= 0x115f,
		r == 0x2329 || r == 0x232a,
		r >= 0x2e80 && r <= 0x303e,
		r >= 0x3040 && r <= 0x33ff,
		r >= 0x3400 && r <= 0x4dbf,
		r >= 0x4e00 && r <= 0xa4cf,
		r >= 0xa960 && r <= 0xa97f,
		r >= 0xac00 && r <= 0xd7a3,
		r >= 0xf900 && r <= 0xfaff,
		r >= 0xfe10 && r <= 0xfe19,
		r >= 0xfe30 && r <= 0xfe6f,
		r >= 0xff00 && r <= 0xff60,
		r >= 0xffe0 && r <= 0xffe6,
		r >= 0x1f300 && r <= 0x1f9ff,
		r >= 0x1fa70 && r <= 0x1faff,
		r >= 0x20000 && r <= 0x3fffd:
		return true
	}
	return false
}

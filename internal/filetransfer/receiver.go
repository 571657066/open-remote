// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package filetransfer

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"unicode"
)

const (
	MaxSize   = 50 << 20
	ChunkSize = 16 << 10
)

type Message struct {
	Kind  string `json:"kind"`
	Name  string `json:"name,omitempty"`
	Size  int64  `json:"size,omitempty"`
	Error string `json:"error,omitempty"`
}

type Receiver struct {
	mu         sync.Mutex
	directory  *os.Root
	pending    *incoming
	savedBytes int64
	savedCount int
}

type incoming struct {
	file          *os.File
	temp, name    string
	want, written int64
}

func Open(directory string) (*Receiver, error) {
	if !filepath.IsAbs(directory) {
		return nil, fmt.Errorf("an absolute receive directory is required")
	}
	root, err := os.OpenRoot(directory)
	if err != nil {
		return nil, err
	}
	return &Receiver{directory: root}, nil
}

// Handle accepts exactly one upload at a time. File data is written to the chosen directory only,
// and the name is published atomically after its complete contents have been received.
func (r *Receiver) Handle(isText bool, data []byte) (Message, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.directory == nil {
		return Message{}, false
	}
	if !isText {
		file := r.pending
		if file == nil {
			return Message{}, false
		}
		if len(data) == 0 || len(data) > ChunkSize || int64(len(data)) > file.want-file.written {
			return r.fail("收到的文件分块无效"), true
		}
		n, err := file.file.Write(data)
		if err != nil || n != len(data) {
			return r.fail("无法写入收件目录"), true
		}
		file.written += int64(n)
		return Message{}, false
	}
	var msg Message
	if len(data) > 1024 || json.Unmarshal(data, &msg) != nil {
		return r.fail("无法读取文件消息"), true
	}
	switch msg.Kind {
	case "offer":
		if r.pending != nil {
			return Message{Kind: "error", Error: "已有一个文件正在传输"}, true
		}
		if r.savedCount >= 50 || msg.Size > 250<<20-r.savedBytes {
			return r.fail("已达到本次会话的收件上限"), true
		}
		if !safeName(msg.Name) || msg.Size < 0 || msg.Size > MaxSize {
			return r.fail("文件名无效，或文件超过 50 MiB"), true
		}
		var nonce [16]byte
		_, _ = rand.Read(nonce[:])
		temp := ".openremote-" + hex.EncodeToString(nonce[:]) + ".part"
		file, err := r.directory.OpenFile(temp, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if err != nil {
			return r.fail("无法打开收件目录"), true
		}
		r.pending = &incoming{file: file, temp: temp, name: msg.Name, want: msg.Size}
		return Message{Kind: "ready"}, true
	case "cancel":
		r.discard()
		return Message{Kind: "cancelled"}, true
	case "finish":
		return r.finish(), true
	default:
		return r.fail("不支持的文件消息"), true
	}
}

func (r *Receiver) finish() Message {
	file := r.pending
	if file == nil || file.written != file.want {
		return r.fail("文件内容不完整")
	}
	if err := file.file.Close(); err != nil {
		return r.fail("无法完成文件写入")
	}
	r.pending.file = nil
	for duplicate := 0; duplicate < 100; duplicate++ {
		name := file.name
		if duplicate != 0 {
			extension := filepath.Ext(name)
			name = fmt.Sprintf("%s (%d)%s", strings.TrimSuffix(name, extension), duplicate, extension)
		}
		err := r.directory.Link(file.temp, name)
		if errors.Is(err, fs.ErrExist) {
			continue
		}
		if err != nil {
			return r.fail("收件目录无法提交文件")
		}
		r.savedBytes += file.want
		r.savedCount++
		r.discard()
		return Message{Kind: "saved", Name: name, Size: file.want}
	}
	return r.fail("收件目录中存在太多同名文件")
}

func (r *Receiver) fail(reason string) Message {
	r.discard()
	return Message{Kind: "error", Error: reason}
}

func (r *Receiver) discard() {
	if r.pending == nil {
		return
	}
	if r.pending.file != nil {
		r.pending.file.Close()
	}
	r.directory.Remove(r.pending.temp)
	r.pending = nil
}

func (r *Receiver) Close() {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.directory == nil {
		return
	}
	r.discard()
	r.directory.Close()
	r.directory = nil
}

// Cancel discards only the in-progress upload; the directory and session quota
// remain usable by a replacement transport.
func (r *Receiver) Cancel() {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.discard()
}

func safeName(name string) bool {
	if len(name) == 0 || len(name) > 180 || strings.TrimSpace(name) != name || strings.HasPrefix(name, ".") || strings.HasSuffix(name, ".") || strings.ContainsAny(name, `<>:"/\|?*`) {
		return false
	}
	for _, c := range name {
		if unicode.IsControl(c) || unicode.Is(unicode.Cf, c) {
			return false
		}
	}
	base, _, _ := strings.Cut(strings.ToUpper(name), ".")
	switch base {
	case "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9":
		return false
	}
	return true
}

// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"encoding/json"
	"sync"

	"github.com/pepedd864/open-remote/internal/filetransfer"
	"github.com/pion/webrtc/v4"
)

// A receiver and its quota belong to the authorized session, not one peer.
// The lock fences new offers against route changes and owns any partial upload.
type sessionFiles struct {
	mu         sync.Mutex
	receiver   *filetransfer.Receiver
	active     *webrtc.PeerConnection
	previous   *webrtc.PeerConnection
	owner      *webrtc.DataChannel
	switching  bool
	rolledBack bool
}

func (s *sessionFiles) prepare() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.active == nil || s.switching || s.owner != nil {
		return false
	}
	s.switching = true
	return true
}

// abort is only valid before ownership has moved to the staged peer.
func (s *sessionFiles) abort() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.switching || s.previous != nil || s.rolledBack {
		return false
	}
	s.switching = false
	return true
}

// activate keeps new file offers fenced until the handoff is confirmed.
func (s *sessionFiles) activate(pc *webrtc.PeerConnection) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.switching || s.previous != nil || s.rolledBack || pc == nil || pc == s.active {
		return false
	}
	s.previous, s.active = s.active, pc
	return true
}

func (s *sessionFiles) finalize(pc *webrtc.PeerConnection) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.switching || s.previous == nil || s.active != pc {
		return false
	}
	s.previous = nil
	s.switching = false
	return true
}

func (s *sessionFiles) rollback(pc *webrtc.PeerConnection) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.switching || pc == nil || s.previous != pc {
		return false
	}
	s.active, s.previous = pc, nil
	s.rolledBack = true
	return true
}

// finishRollback releases the file gate only after the transaction owner has
// confirmed restoration and the new input epoch on both sides.
func (s *sessionFiles) finishRollback(pc *webrtc.PeerConnection) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.switching || !s.rolledBack || pc == nil || s.active != pc || s.previous != nil {
		return false
	}
	s.rolledBack = false
	s.switching = false
	return true
}

func bindFileChannel(pc *webrtc.PeerConnection, files *sessionFiles, events *eventWriter) error {
	channel, err := pc.CreateDataChannel("file-v1", nil)
	if err != nil {
		return err
	}
	channel.OnClose(func() {
		files.mu.Lock()
		defer files.mu.Unlock()
		if files.owner == channel {
			files.receiver.Cancel()
			files.owner = nil
		}
	})
	channel.OnMessage(func(message webrtc.DataChannelMessage) {
		files.mu.Lock()
		if files.active != pc {
			files.mu.Unlock()
			return
		}
		var input filetransfer.Message
		if message.IsString && len(message.Data) <= 1024 && json.Unmarshal(message.Data, &input) == nil && input.Kind == "offer" {
			if files.switching || files.owner != nil {
				files.mu.Unlock()
				body, _ := json.Marshal(filetransfer.Message{Kind: "error", Error: "文件传输或连接切换正在进行"})
				_ = channel.SendText(string(body))
				return
			}
		} else if files.owner != channel {
			files.mu.Unlock()
			return
		}
		reply, send := files.receiver.Handle(message.IsString, message.Data)
		if send {
			if reply.Kind == "ready" {
				files.owner = channel
			}
			if reply.Kind == "saved" || reply.Kind == "error" || reply.Kind == "cancelled" {
				if files.owner == channel {
					files.owner = nil
				}
			}
		}
		files.mu.Unlock()
		if !send {
			return
		}
		if body, err := json.Marshal(reply); err == nil {
			_ = channel.SendText(string(body))
		}
		if reply.Kind == "saved" {
			events.send(Event{Kind: "file-saved", FileName: reply.Name})
		}
	})
	return nil
}

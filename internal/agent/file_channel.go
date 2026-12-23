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
// The lock protects ownership of a partial upload and serializes new offers.
type sessionFiles struct {
	mu       sync.Mutex
	receiver *filetransfer.Receiver
	active   *webrtc.PeerConnection
	owner    *webrtc.DataChannel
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
			if files.owner != nil {
				files.mu.Unlock()
				body, _ := json.Marshal(filetransfer.Message{Kind: "error", Error: "文件传输正在进行"})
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

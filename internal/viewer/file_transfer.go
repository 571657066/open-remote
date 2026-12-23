// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package viewer

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/pepedd864/open-remote/internal/filetransfer"
	"github.com/pion/webrtc/v4"
)

func sendFile(ctx context.Context, channel *webrtc.DataChannel, replies <-chan filetransfer.Message, path string, out *output) error {
	file, err := os.Open(path)
	if err != nil {
		return fmt.Errorf("无法打开所选文件")
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() > filetransfer.MaxSize {
		return fmt.Errorf("请选择 50 MiB 以内的文件")
	}
	body, _ := json.Marshal(filetransfer.Message{Kind: "offer", Name: filepath.Base(path), Size: info.Size()})
	if err = channel.SendText(string(body)); err != nil {
		return err
	}
	await := func(kind string) (filetransfer.Message, error) {
		wait := time.NewTimer(12 * time.Second)
		defer wait.Stop()
		select {
		case reply := <-replies:
			if reply.Kind == kind {
				return reply, nil
			}
			if reply.Error != "" {
				return reply, errors.New(reply.Error)
			}
		case <-ctx.Done():
			return filetransfer.Message{}, ctx.Err()
		case <-wait.C:
		}
		return filetransfer.Message{}, fmt.Errorf("文件通道等待超时")
	}
	complete := false
	defer func() {
		if !complete {
			_ = channel.SendText(`{"kind":"cancel"}`)
			select {
			case <-replies:
			case <-ctx.Done():
			case <-time.After(2 * time.Second):
			}
		}
	}()
	if _, err = await("ready"); err != nil {
		return err
	}
	data := make([]byte, filetransfer.ChunkSize)
	var sent int64
	var last time.Time
	for sent < info.Size() {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		n, err := io.ReadFull(file, data[:min(int64(len(data)), info.Size()-sent)])
		if err != nil {
			return fmt.Errorf("读取文件中断")
		}
		deadline := time.Now().Add(10 * time.Second)
		for channel.BufferedAmount() > 48<<10 {
			if time.Now().After(deadline) || channel.ReadyState() != webrtc.DataChannelStateOpen {
				return fmt.Errorf("文件通道已中断")
			}
			select {
			case <-ctx.Done():
				return ctx.Err()
			case <-time.After(20 * time.Millisecond):
			}
		}
		if err = channel.Send(data[:n]); err != nil {
			return err
		}
		sent += int64(n)
		if time.Since(last) > 200*time.Millisecond {
			p := float64(sent) / float64(info.Size())
			out.event(Event{Kind: "file-progress", Progress: &p})
			last = time.Now()
		}
	}
	if err = channel.SendText(`{"kind":"finish"}`); err != nil {
		return err
	}
	reply, err := await("saved")
	if err != nil {
		return err
	}
	complete = true
	out.event(Event{Kind: "file-saved", Name: strings.TrimSpace(reply.Name)})
	return nil
}

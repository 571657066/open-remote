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

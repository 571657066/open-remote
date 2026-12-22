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

package filetransfer

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"time"
)

func (e *PeerEngine) handleTxInit(m CtrlMessage) {
	if !e.allowHostFS || m.TransferID == 0 || m.Size < 0 {
		_ = e.sendCtrl(CtrlMessage{Kind: "tx_error", TransferID: m.TransferID, Error: "无效的传输请求"})
		return
	}
	rx, offset, err := e.prepareReceiver(m.TransferID, m.TaskKey, m.DestDir, m.RelPath, m.Size, m.ModTime, m.Conflict, m.Resume, nil)
	if err != nil {
		_ = e.sendCtrl(CtrlMessage{Kind: "tx_error", TransferID: m.TransferID, Error: err.Error()})
		return
	}
	_ = rx
	_ = e.sendCtrl(CtrlMessage{Kind: "tx_ready", TransferID: m.TransferID, Offset: offset})
}

func (e *PeerEngine) prepareReceiver(
	txID uint32,
	taskKey, destDir, relPath string,
	size, modTime int64,
	conflict string,
	resume bool,
	onBytes func(delta int, total int64),
) (*rxTransfer, int64, error) {
	e.receiverSetup.Lock()
	defer e.receiverSetup.Unlock()
	select {
	case <-e.closed:
		return nil, 0, fmt.Errorf("连接已关闭")
	default:
	}
	targetDir, baseName, err := ResolveDestTarget(destDir, relPath)
	if err != nil {
		return nil, 0, err
	}
	if taskKey == "" {
		taskKey = fmt.Sprintf("%s|%s|%d", targetDir, relPath, txID)
	}
	e.mu.Lock()
	paused := e.pausedReceivers[taskKey]
	duplicate := e.receivers[txID] != nil
	for _, active := range e.receivers {
		duplicate = duplicate || active.taskKey == taskKey
	}
	e.mu.Unlock()
	if duplicate || (paused != nil && paused.destDir != targetDir) {
		return nil, 0, fmt.Errorf("已有相同的接收任务")
	}
	resume = resume && paused != nil
	f, offset, partPath, metaPath, err := OpenPartForWrite(targetDir, taskKey, size, modTime, resume)
	if err != nil {
		return nil, 0, fmt.Errorf("无法创建接收文件：%w", err)
	}
	hasher := sha256.New()
	if offset > 0 {
		if _, err := f.Seek(0, 0); err != nil {
			_ = f.Close()
			return nil, 0, err
		}
		if _, err := io.CopyN(hasher, f, offset); err != nil {
			_ = f.Close()
			return nil, 0, err
		}
	}
	rx := &rxTransfer{
		txID:     txID,
		taskKey:  taskKey,
		file:     f,
		partPath: partPath,
		metaPath: metaPath,
		destDir:  targetDir,
		baseName: baseName,
		size:     size,
		written:  offset,
		modTime:  modTime,
		conflict: conflict,
		hasher:   hasher,
		onBytes:  onBytes,
	}
	e.mu.Lock()
	delete(e.pausedReceivers, taskKey)
	e.receivers[txID] = rx
	e.mu.Unlock()
	return rx, offset, nil
}

func (e *PeerEngine) onDataFrame(txID uint32, offset uint64, payload []byte) {
	e.mu.Lock()
	rx := e.receivers[txID]
	e.mu.Unlock()
	if rx == nil {
		return
	}
	rx.mu.Lock()
	defer rx.mu.Unlock()
	if rx.file == nil {
		return
	}
	if offset != uint64(rx.written) || rx.written+int64(len(payload)) > rx.size {
		_ = rx.file.Close()
		rx.file = nil
		_ = os.Remove(rx.partPath)
		_ = os.Remove(rx.metaPath)
		e.mu.Lock()
		delete(e.receivers, txID)
		e.mu.Unlock()
		_ = e.sendCtrl(CtrlMessage{Kind: "tx_error", TransferID: txID, Error: "文件分块偏移校验失败"})
		return
	}
	n, err := rx.file.Write(payload)
	if err != nil || n != len(payload) {
		_ = rx.file.Close()
		rx.file = nil
		e.mu.Lock()
		delete(e.receivers, txID)
		e.mu.Unlock()
		_ = e.sendCtrl(CtrlMessage{Kind: "tx_error", TransferID: txID, Error: "写入本地磁盘失败"})
		return
	}
	_, _ = rx.hasher.Write(payload)
	rx.written += int64(n)
	if rx.onBytes != nil {
		rx.onBytes(n, rx.written)
	}
	if rx.finishPending && rx.written == rx.size {
		if rx.finishStop != nil {
			close(rx.finishStop)
			rx.finishStop = nil
		}
		wantSHA := rx.finishSHA
		rx.finishPending = false
		e.mu.Lock()
		delete(e.receivers, txID)
		e.mu.Unlock()
		go e.completeReceiverLockedOffload(rx, wantSHA)
	}
}

func (rx *rxTransfer) stop(keepPart bool) {
	rx.mu.Lock()
	defer rx.mu.Unlock()
	if rx.finishStop != nil {
		close(rx.finishStop)
		rx.finishStop = nil
	}
	if rx.file != nil {
		_ = rx.file.Close()
		rx.file = nil
	}
	if !keepPart {
		_ = os.Remove(rx.partPath)
		_ = os.Remove(rx.metaPath)
	}
}

func (e *PeerEngine) discardPausedReceiver(taskKey string) {
	e.receiverSetup.Lock()
	defer e.receiverSetup.Unlock()
	e.mu.Lock()
	rx := e.pausedReceivers[taskKey]
	delete(e.pausedReceivers, taskKey)
	e.mu.Unlock()
	if rx != nil {
		rx.stop(false)
	}
}

func (e *PeerEngine) stopTransfer(txID uint32, keepPart bool) {
	e.receiverSetup.Lock()
	defer e.receiverSetup.Unlock()
	e.mu.Lock()
	if s := e.senders[txID]; s != nil {
		s.cancel()
		delete(e.senders, txID)
	}
	rx := e.receivers[txID]
	delete(e.receivers, txID)
	if rx != nil && keepPart {
		e.pausedReceivers[rx.taskKey] = rx
	}
	e.mu.Unlock()
	if rx != nil {
		rx.stop(keepPart)
	}
}

func (e *PeerEngine) handleTxPause(txID uint32) {
	e.stopTransfer(txID, true)
}

func (e *PeerEngine) handleTxCancel(txID uint32) {
	e.stopTransfer(txID, false)
}

func (e *PeerEngine) handleTxFinish(m CtrlMessage) {
	e.mu.Lock()
	rx := e.receivers[m.TransferID]
	if rx == nil {
		e.mu.Unlock()
		return
	}
	e.mu.Unlock()

	rx.mu.Lock()
	if rx.file == nil || rx.finishPending {
		rx.mu.Unlock()
		return
	}
	if rx.written < rx.size {
		// fs-ctrl-v2 and fs-data-v2 are distinct SCTP streams; wait for the
		// remaining already-queued binary frames before finalizing.
		rx.finishPending = true
		rx.finishSHA = m.SHA256
		stop := make(chan struct{})
		rx.finishStop = stop
		rx.mu.Unlock()
		go e.watchPendingFinish(m.TransferID, rx, stop)
		return
	}
	rx.mu.Unlock()

	e.mu.Lock()
	if e.receivers[m.TransferID] == rx {
		delete(e.receivers, m.TransferID)
	} else {
		rx = nil
	}
	e.mu.Unlock()
	if rx != nil {
		e.completeReceiverLockedOffload(rx, m.SHA256)
	}
}

func (e *PeerEngine) watchPendingFinish(txID uint32, rx *rxTransfer, stop chan struct{}) {
	timer := time.NewTimer(20 * time.Second)
	defer timer.Stop()
	last := int64(-1)
	for {
		select {
		case <-stop:
			return
		case <-e.closed:
			return
		case <-timer.C:
			rx.mu.Lock()
			cur := rx.written
			stillPending := rx.finishPending
			rx.mu.Unlock()
			if !stillPending {
				return
			}
			if cur != last {
				last = cur
				timer.Reset(20 * time.Second)
				continue
			}
			e.handleTxCancel(txID)
			errMsg := CtrlMessage{Kind: "tx_error", TransferID: txID, Error: "等待文件尾部数据超时"}
			_ = e.sendCtrl(errMsg)
			e.notifyTxWaiter(errMsg)
			return
		}
	}
}

func (e *PeerEngine) completeReceiverLockedOffload(rx *rxTransfer, wantSHA string) {
	savedPath, finalName, skipped, err := e.finalizeReceiver(rx, wantSHA)
	if err != nil {
		rx.stop(false)
		_ = e.sendCtrl(CtrlMessage{Kind: "tx_error", TransferID: rx.txID, Error: err.Error()})
		e.notifyTxWaiter(CtrlMessage{Kind: "tx_error", TransferID: rx.txID, Error: err.Error()})
		return
	}
	doneMsg := CtrlMessage{
		Kind:       "tx_done",
		TransferID: rx.txID,
		SavedPath:  savedPath,
		FinalName:  finalName,
		Skipped:    skipped,
	}
	_ = e.sendCtrl(doneMsg)
	e.notifyTxWaiter(doneMsg)
}

func (e *PeerEngine) finalizeReceiver(rx *rxTransfer, wantSHA string) (string, string, bool, error) {
	rx.mu.Lock()
	defer rx.mu.Unlock()
	if rx.file == nil {
		return "", "", false, fmt.Errorf("接收句柄已关闭")
	}
	if err := rx.file.Close(); err != nil {
		rx.file = nil
		return "", "", false, fmt.Errorf("无法完成文件写入")
	}
	rx.file = nil
	if rx.written != rx.size {
		_ = os.Remove(rx.partPath)
		_ = os.Remove(rx.metaPath)
		return "", "", false, fmt.Errorf("文件大小不完整（收到 %d / %d）", rx.written, rx.size)
	}
	gotSHA := hex.EncodeToString(rx.hasher.Sum(nil))
	if gotSHA != wantSHA {
		_ = os.Remove(rx.partPath)
		_ = os.Remove(rx.metaPath)
		return "", "", false, fmt.Errorf("文件 SHA-256 校验失败")
	}
	return CommitPartFile(rx.partPath, rx.metaPath, rx.destDir, rx.baseName, rx.modTime, rx.conflict)
}

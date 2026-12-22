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
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

const (
	TaskDirectionUpload   = "upload"
	TaskDirectionDownload = "download"

	TaskStateQueued    = "queued"
	TaskStateRunning   = "running"
	TaskStatePaused    = "paused"
	TaskStateCompleted = "completed"
	TaskStateFailed    = "failed"
	TaskStateCancelled = "cancelled"
)

type TaskSnapshot struct {
	ID               string `json:"id"`
	Name             string `json:"name"`
	IsDir            bool   `json:"isDir"`
	Direction        string `json:"direction"`
	State            string `json:"state"`
	SourcePath       string `json:"sourcePath"`
	SourceDir        string `json:"sourceDir"`
	DestDir          string `json:"destDir"`
	TotalBytes       int64  `json:"totalBytes"`
	TransferredBytes int64  `json:"transferredBytes"`
	SpeedBps         int64  `json:"speedBps"`
	TotalFiles       int    `json:"totalFiles"`
	CompletedFiles   int    `json:"completedFiles"`
	SavedPath        string `json:"savedPath,omitempty"`
	Error            string `json:"error,omitempty"`
}

type EnqueueItem struct {
	Path    string `json:"path"`
	Name    string `json:"name,omitempty"`
	IsDir   bool   `json:"isDir,omitempty"`
	Size    int64  `json:"size,omitempty"`
	ModTime int64  `json:"modTime,omitempty"`
}

type taskFile struct {
	srcPath string
	relPath string // relative to task DestDir (e.g. "foo.txt" or "Dir/sub/foo.txt")
	size    int64
	modTime int64
}

type managedTask struct {
	id         string
	name       string
	isDir      bool
	direction  string
	state      string
	sourcePath string
	sourceDir  string
	destDir    string
	conflict   string

	totalBytes       int64
	transferredBytes int64
	completedBytes   int64
	currentFileBytes int64
	speedBps         int64
	totalFiles       int
	completedFiles   int
	savedPath        string
	errorMsg         string

	walked        bool
	destRoot      string
	dirsToCreate  []string
	dirsReady     bool
	files         []taskFile
	currentIdx    int
	resumeCurrent bool

	windowBytes int64
	windowStart time.Time

	cancel        context.CancelFunc
	pausedFlag    atomic.Bool
	cancelledFlag atomic.Bool
}

// TransferManager schedules queued upload/download file and folder tasks over a PeerEngine.
type TransferManager struct {
	engine      *PeerEngine
	concurrency int
	onTasks     func([]TaskSnapshot)
	onRefresh   func(side, dir string)

	mu        sync.Mutex
	tasks     []*managedTask
	running   int
	notifyMu  sync.Mutex
	closeOnce sync.Once
	wake      chan struct{}
	closed    chan struct{}
	dirty     atomic.Bool
}

func NewTransferManager(engine *PeerEngine, concurrency int, onTasks func([]TaskSnapshot), onRefresh func(side, dir string)) *TransferManager {
	if concurrency <= 0 {
		concurrency = 2
	}
	m := &TransferManager{
		engine:      engine,
		concurrency: concurrency,
		onTasks:     onTasks,
		onRefresh:   onRefresh,
		wake:        make(chan struct{}, 1),
		closed:      make(chan struct{}),
	}
	go m.schedulerLoop()
	go m.tickerLoop()
	return m
}

func (m *TransferManager) Close() {
	m.closeOnce.Do(func() {
		m.mu.Lock()
		close(m.closed)
		m.mu.Unlock()
		m.CancelAll()
	})
}

func (m *TransferManager) Enqueue(direction string, items []EnqueueItem, destDir, conflict string) ([]TaskSnapshot, error) {
	if direction != TaskDirectionUpload && direction != TaskDirectionDownload {
		return nil, fmt.Errorf("无效的传输方向")
	}
	if strings.TrimSpace(destDir) == "" || destDir == VirtualComputerPath {
		return nil, fmt.Errorf("此视图下无法接收文件")
	}
	if conflict == "" {
		conflict = "rename"
	}
	if len(items) == 0 {
		return nil, fmt.Errorf("未选择需要传输的文件")
	}

	m.mu.Lock()
	select {
	case <-m.closed:
		m.mu.Unlock()
		return nil, fmt.Errorf("连接已关闭")
	default:
	}
	created := make([]*managedTask, 0, len(items))
	for _, it := range items {
		p := it.Path
		if strings.TrimSpace(p) == "" || p == VirtualComputerPath {
			continue
		}
		isDir := it.IsDir
		size := it.Size
		modTime := it.ModTime
		if direction == TaskDirectionUpload {
			fi, statErr := os.Lstat(p)
			if statErr != nil || (!fi.IsDir() && !fi.Mode().IsRegular()) {
				continue
			}
			isDir = fi.IsDir()
			size = fi.Size()
			modTime = fi.ModTime().Unix()
			if isDir && isDriveRoot(filepath.Clean(p)) {
				continue
			}
		}
		name := it.Name
		if name == "" {
			name = baseAnySlash(p)
		}
		totalBytes := size
		if isDir || totalBytes < 0 {
			totalBytes = 0
		}
		totalFiles := 1
		if isDir {
			totalFiles = 0
		}
		id := rand.Text()
		task := &managedTask{
			id:         id,
			name:       name,
			isDir:      isDir,
			direction:  direction,
			state:      TaskStateQueued,
			sourcePath: p,
			sourceDir:  dirAnySlash(p),
			destDir:    destDir,
			conflict:   conflict,
			totalBytes: totalBytes,
			totalFiles: totalFiles,
		}
		if !isDir {
			task.walked = true
			task.files = []taskFile{{
				srcPath: p,
				relPath: name,
				size:    max(0, size),
				modTime: modTime,
			}}
		}
		m.tasks = append(m.tasks, task)
		created = append(created, task)
	}
	out := make([]TaskSnapshot, len(created))
	for i, t := range created {
		out[i] = t.snapshot()
	}
	m.mu.Unlock()

	if len(created) == 0 {
		return nil, fmt.Errorf("所选项目不支持传输")
	}
	m.emitTasks()
	m.signalWake()
	return out, nil
}

func (m *TransferManager) Pause(taskID string) {
	m.mu.Lock()
	for _, t := range m.tasks {
		if t.id == taskID {
			if t.state == TaskStateQueued {
				t.state = TaskStatePaused
				t.speedBps = 0
			} else if t.state == TaskStateRunning && t.cancel != nil {
				t.pausedFlag.Store(true)
				t.cancel()
			}
			break
		}
	}
	m.mu.Unlock()
	m.emitTasks()
}

func (m *TransferManager) Resume(taskID string) {
	m.mu.Lock()
	for _, t := range m.tasks {
		if t.id == taskID && (t.state == TaskStatePaused || t.state == TaskStateFailed) {
			t.pausedFlag.Store(false)
			t.cancelledFlag.Store(false)
			t.errorMsg = ""
			t.resumeCurrent = t.resumeCurrent || t.currentFileBytes > 0
			t.state = TaskStateQueued
			break
		}
	}
	m.mu.Unlock()
	m.emitTasks()
	m.signalWake()
}

func (m *TransferManager) Cancel(taskID string) {
	var cleanup *managedTask
	m.mu.Lock()
	for _, t := range m.tasks {
		if t.id == taskID {
			switch t.state {
			case TaskStateQueued, TaskStatePaused, TaskStateFailed:
				cleanup = t
				t.state = TaskStateCancelled
				t.speedBps = 0
			case TaskStateRunning:
				t.cancelledFlag.Store(true)
				t.pausedFlag.Store(false)
				if t.cancel != nil {
					t.cancel()
				}
			}
			break
		}
	}
	m.mu.Unlock()
	m.cleanupPartFiles(cleanup)
	m.emitTasks()
}

func (m *TransferManager) Remove(taskID string) {
	var cleanup *managedTask
	m.mu.Lock()
	kept := m.tasks[:0]
	for _, t := range m.tasks {
		if t.id == taskID && isTerminalState(t.state) {
			cleanup = t
			continue
		}
		kept = append(kept, t)
	}
	m.tasks = kept
	m.mu.Unlock()
	m.cleanupPartFiles(cleanup)
	m.emitTasks()
}

func (m *TransferManager) StartAll() {
	m.mu.Lock()
	changed := false
	for _, t := range m.tasks {
		if t.state == TaskStatePaused || t.state == TaskStateFailed {
			t.pausedFlag.Store(false)
			t.cancelledFlag.Store(false)
			t.errorMsg = ""
			t.resumeCurrent = t.resumeCurrent || t.currentFileBytes > 0
			t.state = TaskStateQueued
			changed = true
		}
	}
	m.mu.Unlock()
	if changed {
		m.emitTasks()
		m.signalWake()
	}
}

func (m *TransferManager) PauseAll() {
	m.mu.Lock()
	changed := false
	for _, t := range m.tasks {
		if t.state == TaskStateQueued {
			t.state = TaskStatePaused
			t.speedBps = 0
			changed = true
		} else if t.state == TaskStateRunning && t.cancel != nil {
			t.pausedFlag.Store(true)
			t.cancel()
			changed = true
		}
	}
	m.mu.Unlock()
	if changed {
		m.emitTasks()
	}
}

func (m *TransferManager) CancelAll() {
	var cleanup []*managedTask
	m.mu.Lock()
	changed := false
	for _, t := range m.tasks {
		switch t.state {
		case TaskStateQueued, TaskStatePaused, TaskStateFailed:
			cleanup = append(cleanup, t)
			t.state = TaskStateCancelled
			t.speedBps = 0
			changed = true
		case TaskStateRunning:
			t.cancelledFlag.Store(true)
			t.pausedFlag.Store(false)
			if t.cancel != nil {
				t.cancel()
			}
			changed = true
		}
	}
	m.mu.Unlock()
	for _, t := range cleanup {
		m.cleanupPartFiles(t)
	}
	if changed {
		m.emitTasks()
	}
}

func (m *TransferManager) ClearFinished() {
	var cleanup []*managedTask
	m.mu.Lock()
	kept := m.tasks[:0]
	for _, t := range m.tasks {
		if isTerminalState(t.state) {
			cleanup = append(cleanup, t)
			continue
		}
		kept = append(kept, t)
	}
	m.tasks = kept
	m.mu.Unlock()
	for _, t := range cleanup {
		m.cleanupPartFiles(t)
	}
	m.emitTasks()
}

func (m *TransferManager) Snapshots() []TaskSnapshot {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.snapshotsLocked()
}

func (m *TransferManager) snapshotsLocked() []TaskSnapshot {
	out := make([]TaskSnapshot, len(m.tasks))
	for i, t := range m.tasks {
		out[i] = t.snapshot()
	}
	return out
}

func (t *managedTask) snapshot() TaskSnapshot {
	return TaskSnapshot{
		ID:               t.id,
		Name:             t.name,
		IsDir:            t.isDir,
		Direction:        t.direction,
		State:            t.state,
		SourcePath:       t.sourcePath,
		SourceDir:        t.sourceDir,
		DestDir:          t.destDir,
		TotalBytes:       t.totalBytes,
		TransferredBytes: t.transferredBytes,
		SpeedBps:         t.speedBps,
		TotalFiles:       t.totalFiles,
		CompletedFiles:   t.completedFiles,
		SavedPath:        t.savedPath,
		Error:            t.errorMsg,
	}
}

func (m *TransferManager) cleanupPartFiles(t *managedTask) {
	if t == nil || !t.walked || t.currentIdx >= len(t.files) {
		return
	}
	f := t.files[t.currentIdx]
	key := taskFileKey(t.id, f.relPath)
	if t.direction == TaskDirectionUpload {
		_ = m.engine.sendCtrl(CtrlMessage{Kind: "tx_cancel", TaskKey: key})
		return
	}
	m.engine.discardPausedReceiver(key)
}

func (m *TransferManager) signalWake() {
	select {
	case m.wake <- struct{}{}:
	default:
	}
}

func (m *TransferManager) emitTasks() {
	m.notifyMu.Lock()
	defer m.notifyMu.Unlock()
	if m.onTasks != nil {
		m.onTasks(m.Snapshots())
	}
}

func (m *TransferManager) schedulerLoop() {
	for {
		m.dispatchAvailable()
		select {
		case <-m.wake:
		case <-m.closed:
			return
		}
	}
}

func (m *TransferManager) tickerLoop() {
	ticker := time.NewTicker(200 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-ticker.C:
			m.mu.Lock()
			now := time.Now()
			active := false
			for _, t := range m.tasks {
				if t.state == TaskStateRunning {
					active = true
					elapsed := now.Sub(t.windowStart).Seconds()
					if elapsed >= 0.4 {
						t.speedBps = int64(float64(t.windowBytes) / elapsed)
						if elapsed >= 1.2 {
							t.windowBytes = 0
							t.windowStart = now
						}
					}
				}
			}
			m.mu.Unlock()
			if active || m.dirty.Swap(false) {
				m.emitTasks()
			}
		case <-m.closed:
			return
		}
	}
}

func (m *TransferManager) dispatchAvailable() {
	for {
		m.mu.Lock()
		select {
		case <-m.closed:
			m.mu.Unlock()
			return
		default:
		}
		if m.running >= m.concurrency {
			m.mu.Unlock()
			return
		}
		var next *managedTask
		for _, t := range m.tasks {
			if t.state == TaskStateQueued {
				next = t
				break
			}
		}
		if next == nil {
			m.mu.Unlock()
			return
		}
		ctx, cancel := context.WithCancel(context.Background())
		next.state = TaskStateRunning
		next.cancel = cancel
		next.pausedFlag.Store(false)
		next.cancelledFlag.Store(false)
		next.windowStart = time.Now()
		next.windowBytes = 0
		m.running++
		m.mu.Unlock()

		m.emitTasks()
		go m.runTask(ctx, next)
	}
}

func (m *TransferManager) runTask(ctx context.Context, t *managedTask) {
	defer func() {
		m.mu.Lock()
		m.running--
		if t.cancel != nil {
			t.cancel()
			t.cancel = nil
		}
		t.speedBps = 0
		m.mu.Unlock()
		m.emitTasks()
		m.signalWake()
	}()

	if err := m.prepareTask(ctx, t); err != nil {
		m.finishTaskWithError(t, err)
		return
	}
	if err := m.ensureDestDirs(ctx, t); err != nil {
		m.finishTaskWithError(t, err)
		return
	}

	var lastSavedPath string
	for {
		m.mu.Lock()
		idx := t.currentIdx
		if idx >= len(t.files) {
			m.mu.Unlock()
			break
		}
		f := t.files[idx]
		resume := t.resumeCurrent
		t.resumeCurrent = false
		m.mu.Unlock()

		key := taskFileKey(t.id, f.relPath)
		onOffset := func(offset int64) {
			m.mu.Lock()
			t.currentFileBytes = offset
			t.transferredBytes = t.completedBytes + offset
			m.dirty.Store(true)
			m.mu.Unlock()
		}
		onBytes := func(delta int, total int64) {
			m.mu.Lock()
			t.currentFileBytes = total
			t.transferredBytes = t.completedBytes + total
			t.windowBytes += int64(delta)
			m.dirty.Store(true)
			m.mu.Unlock()
		}

		var res TransferResult
		var err error
		if t.direction == TaskDirectionUpload {
			res, err = m.engine.UploadFile(ctx, key, f.srcPath, t.destDir, f.relPath, t.conflict, resume, t.pausedFlag.Load, onOffset, onBytes)
		} else {
			res, err = m.engine.DownloadFile(ctx, key, f.srcPath, t.destDir, f.relPath, f.size, f.modTime, t.conflict, resume, t.pausedFlag.Load, onOffset, onBytes)
		}
		if err != nil {
			m.finishTaskWithError(t, err)
			return
		}
		lastSavedPath = res.SavedPath

		m.mu.Lock()
		t.completedBytes += f.size
		t.currentFileBytes = 0
		t.transferredBytes = t.completedBytes
		t.completedFiles++
		t.currentIdx++
		m.dirty.Store(true)
		m.mu.Unlock()
	}

	m.mu.Lock()
	t.state = TaskStateCompleted
	t.transferredBytes = t.totalBytes
	if t.isDir {
		if t.direction == TaskDirectionUpload {
			sep := "/"
			if strings.Contains(t.destDir, `\`) {
				sep = `\`
			}
			t.savedPath = strings.TrimRight(t.destDir, `/\`) + sep + t.destRoot
		} else {
			t.savedPath = filepath.Join(t.destDir, t.destRoot)
		}
	} else {
		t.savedPath = lastSavedPath
	}
	dir := t.destDir
	side := "remote"
	if t.direction == TaskDirectionDownload {
		side = "local"
	}
	m.mu.Unlock()
	if m.onRefresh != nil {
		m.onRefresh(side, dir)
	}
}

func (m *TransferManager) prepareTask(ctx context.Context, t *managedTask) error {
	m.mu.Lock()
	alreadyWalked := t.walked
	m.mu.Unlock()
	if alreadyWalked {
		return nil
	}
	var walk WalkResult
	var err error
	if t.direction == TaskDirectionUpload {
		walk, err = WalkDir(t.sourcePath, 0, 0)
	} else {
		walk, err = m.engine.RemoteWalkDir(ctx, t.sourcePath)
	}
	if err != nil {
		return err
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	var root Entry
	if t.direction == TaskDirectionUpload {
		root, err = m.engine.remoteMakeDir(ctx, t.destDir, walk.RootName, folderConflict(t.conflict))
	} else {
		root, err = makeDir(t.destDir, walk.RootName, folderConflict(t.conflict))
	}
	if err != nil {
		return err
	}
	dirs := make([]string, 0, len(walk.Dirs))
	for _, d := range walk.Dirs {
		dirs = append(dirs, path.Join(root.Name, d))
	}
	files := make([]taskFile, 0, len(walk.Files))
	for _, f := range walk.Files {
		files = append(files, taskFile{
			srcPath: f.AbsPath,
			relPath: path.Join(root.Name, f.RelPath),
			size:    f.Size,
			modTime: f.ModTime,
		})
	}
	m.mu.Lock()
	t.walked = true
	t.destRoot = root.Name
	t.dirsToCreate = dirs
	t.files = files
	t.totalFiles = len(files)
	t.totalBytes = walk.TotalBytes
	m.dirty.Store(true)
	m.mu.Unlock()
	return nil
}

// A replaced folder merges into the existing one, so its files can overwrite
// their counterparts; otherwise the folder gets a fresh "name (n)".
func folderConflict(conflict string) string {
	if conflict == "overwrite" {
		return "overwrite"
	}
	return "rename"
}

func (m *TransferManager) ensureDestDirs(ctx context.Context, t *managedTask) error {
	m.mu.Lock()
	ready := t.dirsReady
	dirs := append([]string(nil), t.dirsToCreate...)
	m.mu.Unlock()
	if ready || len(dirs) == 0 {
		return nil
	}
	var err error
	if t.direction == TaskDirectionUpload {
		err = m.engine.RemoteMakeDirTree(ctx, t.destDir, dirs)
	} else {
		err = MakeDirTree(t.destDir, dirs)
	}
	if err != nil {
		return err
	}
	m.mu.Lock()
	t.dirsReady = true
	m.mu.Unlock()
	return nil
}

func (m *TransferManager) finishTaskWithError(t *managedTask, err error) {
	m.mu.Lock()
	if t.cancelledFlag.Load() {
		t.state = TaskStateCancelled
		t.errorMsg = ""
		m.mu.Unlock()
		m.cleanupPartFiles(t)
		return
	}
	defer m.mu.Unlock()
	if t.pausedFlag.Load() || errors.Is(err, context.Canceled) {
		t.state = TaskStatePaused
		t.resumeCurrent = true
		t.errorMsg = ""
		return
	}
	t.state = TaskStateFailed
	t.errorMsg = err.Error()
}

func taskFileKey(taskID, relPath string) string {
	sum := sha256.Sum256([]byte(taskID + "|" + relPath))
	return hex.EncodeToString(sum[:12])
}

func isTerminalState(state string) bool {
	return state == TaskStateCompleted || state == TaskStateCancelled || state == TaskStateFailed
}

func baseAnySlash(p string) string {
	trimmed := strings.TrimRight(p, `/\`)
	if trimmed == "" {
		return p
	}
	idx := strings.LastIndexAny(trimmed, `/\`)
	if idx < 0 {
		return trimmed
	}
	return trimmed[idx+1:]
}

func dirAnySlash(p string) string {
	trimmed := strings.TrimRight(p, `/\`)
	idx := strings.LastIndexAny(trimmed, `/\`)
	if idx < 0 {
		return VirtualComputerPath
	}
	if idx == 0 {
		return trimmed[:1]
	}
	prefix := trimmed[:idx]
	if len(prefix) == 2 && prefix[1] == ':' {
		return prefix + `\`
	}
	return prefix
}

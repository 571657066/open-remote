// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build linux

package appupdate

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestRelaunchAfterExit(t *testing.T) {
	dir := t.TempDir()
	download := filepath.Join(dir, "openremote-update-cache")
	if err := os.MkdirAll(download, 0755); err != nil {
		t.Fatal(err)
	}
	marker := filepath.Join(dir, "launched.txt")
	script := filepath.Join(dir, "fake-app.sh")
	body := "#!/bin/sh\nprintf '%s' \"$OPENREMOTE_UPDATE_CLEANUP\" > " + marker + "\n"
	if err := os.WriteFile(script, []byte(body), 0755); err != nil {
		t.Fatal(err)
	}

	sleeper := exec.Command("sh", "-c", "sleep 0.25")
	if err := sleeper.Start(); err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() { done <- sleeper.Wait() }()

	start := time.Now()
	if err := Run(context.Background(), []string{"relaunch", script, strconv.Itoa(sleeper.Process.Pid), download}, os.Stdout); err != nil {
		t.Fatalf("Run relaunch failed: %v", err)
	}
	<-done
	if elapsed := time.Since(start); elapsed < 200*time.Millisecond {
		t.Fatalf("relaunch did not wait for previous pid (elapsed=%v)", elapsed)
	}

	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		data, err := os.ReadFile(marker)
		if err == nil && strings.TrimSpace(string(data)) == download {
			return
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("relaunched executable did not write cleanup env to %s", marker)
}

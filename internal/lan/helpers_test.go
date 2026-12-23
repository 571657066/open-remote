// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package lan

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"testing"
	"time"

	"github.com/pepedd864/open-remote/internal/agent"
	"github.com/pepedd864/open-remote/internal/filetransfer"
	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pepedd864/open-remote/internal/terminal"
	"github.com/pepedd864/open-remote/internal/viewer"
)

// Exercise the same stdin/stdout protocols used by the desktop and phone
// wrappers. Neither peer has an account, a broker address or a relay.
func TestHelpers(t *testing.T) {
	for _, mode := range []string{"control", "files", "terminal"} {
		t.Run(mode, func(t *testing.T) {
			home := t.TempDir()
			for _, key := range []string{"HOME", "APPDATA", "XDG_CONFIG_HOME"} {
				t.Setenv(key, home)
			}
			ctx, cancel := context.WithTimeout(t.Context(), 15*time.Second)
			a, b := fixtureFor(t, "a"), fixtureFor(t, "b")
			pairFixtures(t, a, b, true)
			if err := a.discover(command{Kind: "probe", Address: b.address}); err != nil {
				t.Fatal(err)
			}
			p, _ := a.peer(b.self.ID)
			hi, hw := io.Pipe()
			hr, ho := io.Pipe()
			vi, vw := io.Pipe()
			vr, vo := io.Pipe()
			exit := make(chan error, 2)
			defer func() {
				cancel()
				hw.Close()
				vw.Close()
				hr.Close()
				vr.Close()
				for range 2 {
					select {
					case <-exit:
					case <-time.After(3 * time.Second):
						t.Error("helper did not stop")
					}
				}
			}()
			run := func(host bool, origin string, in *io.PipeReader, out *io.PipeWriter) {
				defer out.Close()
				var err error
				switch mode {
				case "control":
					if host {
						err = agent.Run(ctx, agent.Config{Origin: origin, Account: true}, in, out)
					} else {
						err = viewer.Run(ctx, origin, false, in, out)
					}
				case "files":
					cfg := filetransfer.SessionConfig{Origin: origin}
					if host {
						err = filetransfer.RunFilesHost(ctx, cfg, in, out)
					} else {
						err = filetransfer.RunFilesClient(ctx, cfg, in, out)
					}
				case "terminal":
					err = terminal.Run(ctx, origin, host, false, in, out)
				}
				exit <- err
			}
			go run(true, b.origin, hi, ho)
			go run(false, a.origin, vi, vo)
			events := make(chan event, 128)
			go func() {
				s := bufio.NewScanner(hr)
				for s.Scan() {
					var e event
					if json.Unmarshal(s.Bytes(), &e) == nil {
						events <- e
					}
				}
			}()
			go io.Copy(io.Discard, vr)
			wait := func(kind string) event {
				t.Helper()
				for {
					select {
					case e := <-events:
						if e["kind"] == kind {
							return e
						}
						if e["kind"] == "error" {
							t.Fatalf("waiting for %s: %v", kind, e)
						}
					case err := <-exit:
						exit <- err
						t.Fatalf("early exit waiting for %s: %v", kind, err)
					case <-ctx.Done():
						t.Fatalf("timeout waiting for %s", kind)
					}
				}
			}
			send := func(obj event) {
				t.Helper()
				data, _ := json.Marshal(obj)
				var e error
				if mode == "control" {
					e = hostio.Write(hw, hostio.Frame{Kind: hostio.Command, Data: data})
				} else {
					_, e = hw.Write(append(data, '\n'))
				}
				if e != nil {
					t.Fatal(e)
				}
			}
			send(event{"device": event{"id": b.self.ID, "accepts": true, "platform": "windows", "name": "Host"}, "token": b.hostToken, "user": a.self.Pin, "source": a.self.ID})
			wait("ready")
			if err := json.NewEncoder(vw).Encode(event{"kind": "connect", "token": p.token, "source": a.self.ID, "target": b.self.ID, "mode": mode, "profile": "balanced"}); err != nil {
				t.Fatal(err)
			}
			req := wait("request")
			if req["account"] == true || req["assist"] == true {
				t.Fatal("unexpected account privileges")
			}
			if mode == "terminal" {
				send(event{"kind": "decision", "allow": true, "id": req["id"]})
			} else {
				send(event{"kind": "approval", "mode": mode})
			}
			wait("connected")
			b.forget(a.self.ID)
		})
	}
}

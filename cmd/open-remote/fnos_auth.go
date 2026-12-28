// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OpenRemote contributors. No warranty.

package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"strings"
	"time"

	"github.com/pepedd864/open-remote/internal/fnosgw"
)

// runFnosAuth implements `open-remote fnos-auth <login|status|logout>`.
// Credentials are accepted as a JSON object on stdin so passwords never
// appear on the process command line:
//
//	{"server":"https://enheng.shenzhuo.vip/app/openremote","username":"...","password":"...","otp":""}
func runFnosAuth(ctx context.Context, args []string) error {
	sub := "status"
	if len(args) > 0 {
		sub = args[0]
		args = args[1:]
	}
	fs := flag.NewFlagSet("fnos-auth "+sub, flag.ContinueOnError)
	serverFlag := fs.String("server", "", "OpenRemote server base URL (may include /app/... prefix)")
	userFlag := fs.String("user", "", "fnOS username")
	passFlag := fs.String("pass", "", "fnOS password (prefer stdin JSON)")
	otpFlag := fs.String("otp", "", "fnOS two-factor verification code")
	verifyFlag := fs.Bool("verify", false, "verify cached cookie against fnOS /app/token")
	_ = fs.Parse(args)

	var in struct {
		Server   string `json:"server"`
		Origin   string `json:"origin"`
		Username string `json:"username"`
		Password string `json:"password"`
		OTP      string `json:"otp"`
	}
	if sub != "logout" {
		if data, err := io.ReadAll(io.LimitReader(os.Stdin, 64<<10)); err == nil && len(strings.TrimSpace(string(data))) > 0 {
			_ = json.Unmarshal(data, &in)
		}
	}
	server := strings.TrimSpace(*serverFlag)
	if server == "" {
		server = strings.TrimSpace(in.Server)
	}
	if server == "" {
		server = strings.TrimSpace(in.Origin)
	}

	out := func(ok bool, extra map[string]any) {
		m := map[string]any{"ok": ok}
		for k, v := range extra {
			m[k] = v
		}
		b, _ := json.Marshal(m)
		fmt.Fprintln(os.Stdout, string(b))
	}

	switch sub {
	case "login":
		username := *userFlag
		if username == "" {
			username = in.Username
		}
		password := *passFlag
		if password == "" {
			password = in.Password
		}
		otp := *otpFlag
		if otp == "" {
			otp = in.OTP
		}
		lctx, cancel := context.WithTimeout(ctx, 45*time.Second)
		defer cancel()
		e, err := fnosgw.Login(lctx, server, username, password, otp)
		if err != nil {
			out(false, map[string]any{"error": err.Error()})
			os.Exit(1)
		}
		out(true, map[string]any{
			"origin":  e.Origin,
			"server":  e.Server,
			"cookie":  e.Cookie,
			"savedTo": fnosgw.FilePath(),
		})
		return nil

	case "status":
		e, err := fnosgw.Load()
		if err != nil {
			out(true, map[string]any{"loggedIn": false})
			return nil
		}
		valid := false
		if *verifyFlag && e.Cookie != "" {
			vctx, cancel := context.WithTimeout(ctx, 12*time.Second)
			checkOrigin := e.Origin
			if server != "" {
				// Verify against the root origin of the requested server.
				u := strings.TrimSpace(server)
				_ = u
			}
			req, rerr := newVerifyRequest(vctx, checkOrigin, e.Cookie)
			if rerr == nil {
				resp, derr := newVerifyClient().Do(req)
				if derr == nil {
					valid = resp.StatusCode == 200
					resp.Body.Close()
				}
			}
			cancel()
		}
		m := map[string]any{
			"loggedIn":  e.Cookie != "",
			"origin":    e.Origin,
			"server":    e.Server,
			"username":  e.Username,
			"updatedAt": e.UpdatedAt,
			"cookie":    e.Cookie,
		}
		if *verifyFlag {
			m["valid"] = valid
		}
		out(true, m)
		return nil

	case "logout":
		p := fnosgw.FilePath()
		if p != "" {
			_ = os.Remove(p)
		}
		out(true, map[string]any{"loggedOut": true})
		return nil

	default:
		return fmt.Errorf("unknown fnos-auth subcommand %q (want login, status, logout)", sub)
	}
}

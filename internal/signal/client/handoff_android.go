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

//go:build android && cgo

package client

/*
#cgo LDFLAGS: -landroid
#include <android/multinetwork.h>
#include <netdb.h>
#include <stdlib.h>
#include <stdio.h>
#include <arpa/inet.h>

static int addresses(net_handle_t network, const char *host, char *out, int size) {
 struct addrinfo hints = {0}, *list = NULL;
 hints.ai_socktype = SOCK_STREAM;
 hints.ai_family = AF_UNSPEC;
 int err = android_getaddrinfofornetwork(network, host, NULL, &hints, &list);
 if (err) return err;
 int n = 0;
 for (struct addrinfo *a=list; a && n<size; a=a->ai_next) {
  char ip[INET6_ADDRSTRLEN];
  if (getnameinfo(a->ai_addr, a->ai_addrlen, ip, sizeof(ip), NULL, 0, NI_NUMERICHOST)) continue;
  int written = snprintf(out+n, size-n, "%s ", ip);
  if (written<0 || written>=size-n) {out[n]=0;break;}
  n+=written;
 }
 freeaddrinfo(list);
 return n==0 ? EAI_NONAME : 0;
}
*/
import "C"

import (
	"context"
	"net"
	"strings"
	"syscall"
	"unsafe"
)

// The NDK resolver can finish after Go cancels a request. Bound outstanding
// calls and never allow a late result to reach another viewer.
var resolving = make(chan struct{}, 8)

func lookupOnNetwork(ctx context.Context, handle uint64, host string) ([]string, error) {
	if net.ParseIP(host) != nil {
		return []string{host}, nil
	}
	select {
	case resolving <- struct{}{}:
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	done := make(chan []string, 1)
	go func() {
		defer func() { <-resolving }()
		h := C.CString(host)
		defer C.free(unsafe.Pointer(h))
		var buf [2048]C.char
		if C.addresses(C.net_handle_t(handle), h, &buf[0], C.int(len(buf))) != 0 {
			done <- nil
			return
		}
		done <- strings.Fields(C.GoString(&buf[0]))
	}()
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case ips := <-done:
		if len(ips) == 0 {
			return nil, &net.DNSError{Err: "network DNS unavailable", Name: host, IsTemporary: true}
		}
		return ips, nil
	}
}

func handoffRoute(ctx context.Context, handle uint64, second bool, mark func(string)) routeDialer {
	return func(_ context.Context, network, addr string) (net.Conn, error) {
		if handle == 0 {
			return nil, &net.OpError{Op: "default network", Net: network, Err: syscall.ENETUNREACH}
		}
		host, port, err := net.SplitHostPort(addr)
		if err != nil {
			return nil, err
		}
		mark("dns_start")
		ips, err := lookupOnNetwork(ctx, handle, host)
		if err != nil {
			mark("dns_failed")
			return nil, err
		}
		mark("dns_ready")
		if second && len(ips) > 1 {
			// Prefer the other address family for a stalled first connection.
			other := 1
			for i, ip := range ips[1:] {
				if strings.Contains(ip, ":") != strings.Contains(ips[0], ":") {
					other = i + 1
					break
				}
			}
			ips[0], ips[other] = ips[other], ips[0]
		}
		d := net.Dialer{Control: func(_, _ string, raw syscall.RawConn) error {
			var bindErr error
			err := raw.Control(func(fd uintptr) {
				if rc, e := C.android_setsocknetwork(C.net_handle_t(handle), C.int(fd)); rc != 0 {
					bindErr = e
					if bindErr == nil {
						bindErr = syscall.ENETUNREACH
					}
				}
			})
			if err != nil {
				return err
			}
			if bindErr != nil {
				mark("bind_failed")
				return bindErr
			}
			mark("socket_bound")
			return nil
		}}
		for _, ip := range ips {
			mark("tcp_start")
			var c net.Conn
			c, err = d.DialContext(ctx, network, net.JoinHostPort(ip, port))
			if err == nil {
				mark("tcp_ready")
				return c, nil
			}
			mark("tcp_failed")
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
		}
		return nil, err
	}
}

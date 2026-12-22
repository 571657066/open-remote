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

package signal

import (
	"context"

	"github.com/coder/websocket"

	sigclient "github.com/pepedd864/open-remote/internal/signal/client"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
)

const (
	ModeView     = sigproto.ModeView
	ModeControl  = sigproto.ModeControl
	ModeFiles    = sigproto.ModeFiles
	ModeTerminal = sigproto.ModeTerminal
	ModeDisplay  = sigproto.ModeDisplay
	messageLimit = sigproto.MessageLimit
)

type (
	ICEServer         = sigproto.ICEServer
	DeviceLabel       = sigproto.DeviceLabel
	Credentials       = sigproto.Credentials
	LoginDevice       = sigproto.LoginDevice
	AccountSession    = sigproto.AccountSession
	DeviceDetails     = sigproto.DeviceDetails
	Device            = sigproto.Device
	DisplayInvitation = sigproto.DisplayInvitation
	toolEvent         = sigproto.ToolEvent
	Message           = sigproto.Message
	Profile           = sigproto.Profile
)

func OnlyLoopbackTURN(servers []ICEServer) bool {
	return sigproto.OnlyLoopbackTURN(servers)
}

func VideoProfile(name string) (Profile, bool) {
	return sigproto.VideoProfile(name)
}

func isLoopback(host string) bool {
	return sigclient.IsLoopback(host)
}

func Endpoint(origin, role string) (string, error) {
	return sigclient.Endpoint(origin, role)
}

func Dial(ctx context.Context, origin, role string) (*websocket.Conn, error) {
	return sigclient.Dial(ctx, origin, role)
}

func DialAuthorized(ctx context.Context, origin, role, token string) (*websocket.Conn, error) {
	return sigclient.DialAuthorized(ctx, origin, role, token)
}

func Read(ctx context.Context, conn *websocket.Conn) (Message, error) {
	return sigclient.Read(ctx, conn)
}

func Write(ctx context.Context, conn *websocket.Conn, msg Message) error {
	return sigclient.Write(ctx, conn, msg)
}

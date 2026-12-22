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

package winsvc

import (
	"errors"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

var procSendSAS = windows.NewLazySystemDLL("sas.dll").NewProc("SendSAS")

// sendSAS raises Ctrl+Alt+Del on the console, as the keys would. Windows
// only lets services do it when the SoftwareSASGeneration policy allows
// services (1) or services and ease-of-access apps (3); without either it
// is switched to 1 here, as other remote-control tools do.
func sendSAS() error {
	if err := procSendSAS.Find(); err != nil {
		return errors.New("SendSAS is not available")
	}
	const policy = `SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System`
	if k, _, err := registry.CreateKey(registry.LOCAL_MACHINE, policy, registry.QUERY_VALUE|registry.SET_VALUE); err == nil {
		if v, _, err := k.GetIntegerValue("SoftwareSASGeneration"); err != nil || (v != 1 && v != 3) {
			k.SetDWordValue("SoftwareSASGeneration", 1)
		}
		k.Close()
	}
	// FALSE: called by a service (not an ease-of-access app).
	procSendSAS.Call(0)
	return nil
}

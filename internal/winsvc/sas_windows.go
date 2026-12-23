// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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

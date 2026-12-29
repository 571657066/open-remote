// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only.

//go:build windows

package winsvc

import (
	"errors"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/svc/mgr"
)

const (
	aclRevisionValue   = 2
	serviceStartRight  = 0x0010
	serviceStopRight   = 0x0020
	serviceQueryStatus = 0x0004
	serviceQueryConfig = 0x0001
	readControlRight   = 0x00020000
	maxDWORDIndex      = 0xFFFFFFFF
)

var (
	advapiControl     = windows.NewLazySystemDLL("advapi32.dll")
	procInitializeAcl = advapiControl.NewProc("InitializeAcl")
	procAddAce        = advapiControl.NewProc("AddAce")
	procAddAllowedAce = advapiControl.NewProc("AddAccessAllowedAce")
)

// grantServiceUserControl lets non-elevated app launches start and stop the
// OpenRemote service without a UAC prompt, while preserving the existing DACL
// entries for SYSTEM and Administrators.
func grantServiceUserControl(s *mgr.Service) error {
	if s == nil || s.Handle == 0 {
		return errors.New("nil service handle")
	}
	sd, err := windows.GetSecurityInfo(s.Handle, windows.SE_SERVICE, windows.DACL_SECURITY_INFORMATION)
	if err != nil {
		return err
	}
	dacl, _, err := sd.DACL()
	if err != nil {
		return err
	}
	var oldSize uint32 = 128
	if dacl != nil {
		hdr := unsafe.Slice((*byte)(unsafe.Pointer(dacl)), 8)
		oldSize = uint32(hdr[2]) | uint32(hdr[3])<<8
	}
	// Room for the original ACL plus the new ACE.
	buf := make([]byte, int(oldSize)+256)
	newACL := (*windows.ACL)(unsafe.Pointer(&buf[0]))
	r, _, callErr := procInitializeAcl.Call(uintptr(unsafe.Pointer(newACL)), uintptr(len(buf)), aclRevisionValue)
	if r == 0 {
		return callErr
	}
	if dacl != nil {
		for i := uint32(0); i < uint32(dacl.AceCount); i++ {
			var ace *windows.ACCESS_ALLOWED_ACE
			if err := windows.GetAce(dacl, i, &ace); err != nil || ace == nil {
				continue
			}
			size := *(*uint16)(unsafe.Add(unsafe.Pointer(ace), 2))
			r, _, callErr = procAddAce.Call(uintptr(unsafe.Pointer(newACL)), aclRevisionValue, maxDWORDIndex,
				uintptr(unsafe.Pointer(ace)), uintptr(size))
			if r == 0 {
				return callErr
			}
		}
	}
	sid, err := windows.CreateWellKnownSid(windows.WinAuthenticatedUserSid)
	if err != nil {
		return err
	}
	mask := serviceStartRight | serviceStopRight | serviceQueryStatus | serviceQueryConfig | readControlRight
	r, _, callErr = procAddAllowedAce.Call(uintptr(unsafe.Pointer(newACL)), aclRevisionValue, uintptr(mask),
		uintptr(unsafe.Pointer(sid)))
	if r == 0 {
		return callErr
	}
	return windows.SetSecurityInfo(s.Handle, windows.SE_SERVICE, windows.DACL_SECURITY_INFORMATION, nil, nil, newACL, nil)
}

func startService() error {
	m, err := mgr.Connect()
	if err != nil {
		return err
	}
	defer m.Disconnect()
	s, err := m.OpenService(Name)
	if err != nil {
		return err
	}
	defer s.Close()
	return SetRunning(s, true)
}

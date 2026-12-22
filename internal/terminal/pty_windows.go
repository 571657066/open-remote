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

package terminal

import (
	"golang.org/x/sys/windows"
	"os"
	"path/filepath"
	"unsafe"
)

func privateDirectory(dir string) error {
	user, err := windows.GetCurrentProcessToken().GetTokenUser()
	if err != nil {
		return err
	}
	sd, err := windows.SecurityDescriptorFromString("D:P(A;OICI;FA;;;" + user.User.Sid.String() + ")")
	if err != nil {
		return err
	}
	if err = os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	if i, e := os.Lstat(dir); e != nil || !i.IsDir() {
		return os.ErrPermission
	}
	acl, _, err := sd.DACL()
	if err != nil {
		return err
	}
	return windows.SetNamedSecurityInfo(dir, windows.SE_FILE_OBJECT, windows.DACL_SECURITY_INFORMATION|windows.PROTECTED_DACL_SECURITY_INFORMATION, nil, nil, acl, nil)
}

type conpty struct {
	reader, writer *os.File
	h, job         windows.Handle
}

func (c *conpty) Read(b []byte) (int, error)  { return c.reader.Read(b) }
func (c *conpty) Write(b []byte) (int, error) { return c.writer.Write(b) }
func (c *conpty) Resize(x, y int) error {
	return windows.ResizePseudoConsole(c.h, windows.Coord{X: int16(x), Y: int16(y)})
}
func (c *conpty) Close() error {
	if c.job != 0 {
		windows.CloseHandle(c.job)
	}
	c.writer.Close()
	c.reader.Close()
	if c.h != 0 {
		windows.ClosePseudoConsole(c.h)
	}
	return nil
}
func openConsole(x, y int) (console, error) {
	if err := windows.NewLazySystemDLL("kernel32.dll").NewProc("CreatePseudoConsole").Find(); err != nil {
		return nil, err
	}
	in, w, e := os.Pipe()
	if e != nil {
		return nil, e
	}
	defer in.Close()
	r, out, e := os.Pipe()
	if e != nil {
		w.Close()
		return nil, e
	}
	defer out.Close()
	c := &conpty{reader: r, writer: w}
	ok := false
	defer func() {
		if !ok {
			c.Close()
		}
	}()
	e = windows.CreatePseudoConsole(windows.Coord{X: int16(x), Y: int16(y)}, windows.Handle(in.Fd()), windows.Handle(out.Fd()), 0, &c.h)
	if e != nil {
		return nil, e
	}
	attrs, e := windows.NewProcThreadAttributeList(1)
	if e != nil {
		return nil, e
	}
	defer attrs.Delete()
	// ConPTY takes the HPCON value itself, unlike pointer-valued attributes.
	if e = attrs.Update(windows.PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, *(*unsafe.Pointer)(unsafe.Pointer(&c.h)), unsafe.Sizeof(c.h)); e != nil {
		return nil, e
	}
	var si windows.StartupInfoEx
	si.Cb = uint32(unsafe.Sizeof(si))
	// Bind child stdio to the pseudoconsole instead of inheriting the parent's
	// redirected JSON-lines stdout/stderr pipes.
	si.Flags = windows.STARTF_USESTDHANDLES
	si.ProcThreadAttributeList = attrs.List()
	root, e := windows.GetSystemDirectory()
	if e != nil {
		return nil, e
	}
	shell, e := windows.UTF16PtrFromString(filepath.Join(root, "WindowsPowerShell", "v1.0", "powershell.exe"))
	if e != nil {
		return nil, e
	}
	home, e := os.UserHomeDir()
	if e != nil {
		return nil, e
	}
	cwd, e := windows.UTF16PtrFromString(home)
	if e != nil {
		return nil, e
	}
	c.job, e = windows.CreateJobObject(nil, nil)
	if e != nil {
		return nil, e
	}
	var limit windows.JOBOBJECT_EXTENDED_LIMIT_INFORMATION
	limit.BasicLimitInformation.LimitFlags = windows.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
	if _, e = windows.SetInformationJobObject(c.job, windows.JobObjectExtendedLimitInformation, uintptr(unsafe.Pointer(&limit)), uint32(unsafe.Sizeof(limit))); e != nil {
		return nil, e
	}
	var pi windows.ProcessInformation
	if e = windows.CreateProcess(shell, nil, nil, nil, false, windows.EXTENDED_STARTUPINFO_PRESENT|windows.CREATE_SUSPENDED, nil, cwd, &si.StartupInfo, &pi); e != nil {
		return nil, e
	}
	defer windows.CloseHandle(pi.Thread)
	defer func() {
		if !ok {
			windows.CloseHandle(pi.Process)
		}
	}()
	if e = windows.AssignProcessToJobObject(c.job, pi.Process); e != nil {
		windows.TerminateProcess(pi.Process, 1)
		return nil, e
	}
	if _, e = windows.ResumeThread(pi.Thread); e != nil {
		return nil, e
	}
	go func() {
		defer windows.CloseHandle(pi.Process)
		windows.WaitForSingleObject(pi.Process, windows.INFINITE)
		c.reader.Close()
	}()
	ok = true
	return c, nil
}

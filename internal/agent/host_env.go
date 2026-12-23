// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"net"
	"os/exec"
	"runtime"
	"runtime/debug"
	"strings"
	"sync"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

var (
	agentGitOnce sync.Once
	agentGitVal  string

	darwinPortsOnce sync.Once
	darwinPortsMap  map[string]string
)

func agentGitVersion() string {
	agentGitOnce.Do(func() {
		info, ok := debug.ReadBuildInfo()
		if !ok {
			return
		}
		var commit string
		var dirty bool
		for _, s := range info.Settings {
			switch s.Key {
			case "vcs.revision":
				if len(s.Value) >= 7 {
					commit = s.Value[:7]
				} else {
					commit = s.Value
				}
			case "vcs.modified":
				dirty = s.Value == "true"
			}
		}
		if commit != "" && dirty {
			commit += "-dirty"
		}
		agentGitVal = commit
	})
	return agentGitVal
}

func darwinHardwarePorts() map[string]string {
	darwinPortsOnce.Do(func() {
		darwinPortsMap = map[string]string{}
		if runtime.GOOS != "darwin" {
			return
		}
		out, err := exec.Command("networksetup", "-listallhardwareports").Output()
		if err != nil {
			return
		}
		var currentPort string
		for _, line := range strings.Split(string(out), "\n") {
			line = strings.TrimSpace(line)
			if strings.HasPrefix(line, "Hardware Port:") {
				currentPort = strings.TrimSpace(strings.TrimPrefix(line, "Hardware Port:"))
			} else if strings.HasPrefix(line, "Device:") && currentPort != "" {
				dev := strings.TrimSpace(strings.TrimPrefix(line, "Device:"))
				darwinPortsMap[dev] = currentPort
				currentPort = ""
			}
		}
	})
	return darwinPortsMap
}

func classifyNic(name string, flags net.Flags) string {
	if flags&net.FlagLoopback != 0 {
		return "loopback"
	}
	low := strings.ToLower(name)
	if runtime.GOOS == "darwin" {
		if port := strings.ToLower(darwinHardwarePorts()[name]); port != "" {
			switch {
			case strings.Contains(port, "wi-fi") || strings.Contains(port, "airport"):
				return "wifi"
			case strings.Contains(port, "ethernet") || strings.Contains(port, "lan") || strings.Contains(port, "thunderbolt") || strings.Contains(port, "usb"):
				return "ethernet"
			case strings.Contains(port, "bridge"):
				return "bridge"
			}
		}
	}
	switch {
	// Hyper-V "vEthernet (…)" adapters are virtual despite the "ethernet" in the name.
	case strings.HasPrefix(low, "vethernet"):
		return "virtual"
	case strings.Contains(low, "wi-fi") || strings.Contains(low, "wifi") || strings.Contains(low, "wlan") || strings.Contains(low, "wireless") || strings.Contains(low, "无线") ||
		strings.HasPrefix(low, "wlp") || strings.HasPrefix(low, "wlo") || strings.HasPrefix(low, "wls") || strings.HasPrefix(low, "wlx"):
		return "wifi"
	case strings.Contains(low, "ethernet") || strings.Contains(low, "以太网") || strings.HasPrefix(low, "eth") ||
		strings.HasPrefix(low, "enp") || strings.HasPrefix(low, "ens") || strings.HasPrefix(low, "eno") || strings.HasPrefix(low, "enx"):
		return "ethernet"
	case strings.Contains(low, "utun") || strings.Contains(low, "tailscale") || strings.Contains(low, "wireguard") || strings.Contains(low, "wintun") || strings.Contains(low, "tap") || strings.Contains(low, "tun") ||
		strings.HasPrefix(low, "veth") || strings.HasPrefix(low, "cni") || strings.HasPrefix(low, "podman"):
		return "virtual"
	case strings.HasPrefix(low, "awdl") || strings.HasPrefix(low, "llw"):
		return "awdl"
	case strings.HasPrefix(low, "bridge") || strings.HasPrefix(low, "br-") || strings.HasPrefix(low, "docker") || strings.HasPrefix(low, "virbr"):
		return "bridge"
	default:
		return "other"
	}
}

func selectedLocalNic(pc *webrtc.PeerConnection) (string, string) {
	if pc == nil {
		return "", ""
	}
	sctp := pc.SCTP()
	if sctp == nil || sctp.Transport() == nil || sctp.Transport().ICETransport() == nil {
		return "", ""
	}
	pair, err := sctp.Transport().ICETransport().GetSelectedCandidatePair()
	if err != nil || pair == nil || pair.Local == nil || pair.Local.Address == "" {
		return "", ""
	}
	target := net.ParseIP(pair.Local.Address)
	if target == nil {
		return "", ""
	}
	ifaces, err := net.Interfaces()
	if err != nil {
		return "", ""
	}
	for _, iface := range ifaces {
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			var ip net.IP
			switch v := a.(type) {
			case *net.IPNet:
				ip = v.IP
			case *net.IPAddr:
				ip = v.IP
			}
			if ip != nil && ip.Equal(target) {
				return iface.Name, classifyNic(iface.Name, iface.Flags)
			}
		}
	}
	return "", ""
}

func enrichHostEnv(base *hostio.HostEnvironment, pc *webrtc.PeerConnection) *hostio.HostEnvironment {
	var env hostio.HostEnvironment
	if base != nil {
		env = *base
	}
	if env.OS == "" {
		env.OS = runtime.GOOS
	}
	fillPlatformHostEnv(&env)
	if env.GitVersion == "" {
		env.GitVersion = agentGitVersion()
	}
	if env.NicName == "" || env.NicType == "" {
		name, kind := selectedLocalNic(pc)
		if env.NicName == "" {
			env.NicName = name
		}
		if env.NicType == "" {
			env.NicType = kind
		}
	}
	return hostio.SanitizeHostEnv(&env)
}

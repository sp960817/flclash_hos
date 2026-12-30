//go:build ohos

package main

// Host regression for the OHOS libc interface getter. Compile with `-tags ohos`
// on the host; it exercises the production interfaces()/installPlatform code
// (which uses getifaddrs and sets AltAddrs) against netmon's interface list.
//
// The leaky baseline models the two calls in the OHOS Go fork's
// net/interface_table_openharmony.go: interfaceTable opens one AF_INET
// SOCK_DGRAM socket, and interfaceAddrTable opens another per interface, and
// neither closes them. The fixed path must open zero sockets per scan.

import (
	"net"
	"os"
	"syscall"
	"testing"

	"github.com/sagernet/tailscale/net/netmon"
)

func openFDS(t *testing.T) int {
	t.Helper()
	for _, dir := range []string{"/proc/self/fd", "/dev/fd"} {
		entries, err := os.ReadDir(dir)
		if err == nil {
			return len(entries)
		}
	}
	t.Fatal("no fd directory readable")
	return 0
}

var simulatedLeaks []int

func leakyInterfaces() ([]netmon.Interface, error) {
	base, err := interfaces()
	if err != nil {
		return nil, err
	}
	table, err := syscall.Socket(syscall.AF_INET, syscall.SOCK_DGRAM, 0)
	if err != nil {
		return nil, err
	}
	simulatedLeaks = append(simulatedLeaks, table)
	out := make([]netmon.Interface, 0, len(base))
	for _, iface := range base {
		addr, err := syscall.Socket(syscall.AF_INET, syscall.SOCK_DGRAM, 0)
		if err != nil {
			return nil, err
		}
		simulatedLeaks = append(simulatedLeaks, addr)
		// Nil AltAddrs is what the old getter lacked; netmon falls back to
		// net.Interface.Addrs, which on the OHOS fork opens interfaceAddrTable.
		out = append(out, netmon.Interface{Interface: &net.Interface{
			Index: iface.Index, Name: iface.Name, Flags: iface.Flags,
		}})
	}
	return out, nil
}

func scan(ifaces []netmon.Interface) {
	for _, iface := range ifaces {
		_, _ = iface.Addrs()
	}
}

func TestOHOSInterfaceGetterFDs(t *testing.T) {
	const baselineRounds, fixedRounds = 4, 4
	const baselineIters, fixedIters = 16, 256

	netmon.RegisterInterfaceGetter(leakyInterfaces)
	first, err := netmon.GetInterfaceList()
	if err != nil {
		t.Fatal(err)
	}
	if len(first) == 0 {
		t.Fatal("no interfaces on host")
	}
	simulatedLeaks = nil
	base := openFDS(t)
	baseline := make([]int, 0, baselineRounds)
	for range baselineRounds {
		for range baselineIters {
			ifaces, err := netmon.GetInterfaceList()
			if err != nil {
				t.Fatal(err)
			}
			scan(ifaces)
		}
		baseline = append(baseline, openFDS(t)-base)
	}
	perIter := 1 + len(first)
	for round, fd := range baseline {
		if want := (round + 1) * baselineIters * perIter; fd != want {
			t.Fatalf("baseline round %d: fds %d want %d", round+1, fd, want)
		}
	}
	for _, fd := range simulatedLeaks {
		syscall.Close(fd)
	}
	simulatedLeaks = nil
	if got := openFDS(t) - base; got != 0 {
		t.Fatalf("closing baseline simulated leaks left %d fds", got)
	}

	installPlatform()
	first, err = netmon.GetInterfaceList()
	if err != nil {
		t.Fatal(err)
	}
	for _, iface := range first {
		if iface.AltAddrs == nil {
			t.Fatalf("%s has nil AltAddrs; Addrs would fall back to leaking net.Interface.Addrs", iface.Name)
		}
	}
	t.Logf("baseline (simulated OHOS Go fork): %d interfaces, %d sockets/iteration, rounds %v",
		len(first), perIter, baseline)
	fixedBase := openFDS(t)
	fixed := make([]int, 0, fixedRounds)
	for range fixedRounds {
		for range fixedIters {
			ifaces, err := netmon.GetInterfaceList()
			if err != nil {
				t.Fatal(err)
			}
			scan(ifaces)
		}
		fixed = append(fixed, openFDS(t)-fixedBase)
	}
	t.Logf("fixed (libc getifaddrs getter): %d interfaces, rounds %v (fd delta)", len(first), fixed)
	for round, fd := range fixed {
		if fd != 0 {
			t.Fatalf("fixed round %d: leaked %d fds", round+1, fd)
		}
	}
}

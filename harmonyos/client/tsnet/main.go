package main

/*
#cgo LDFLAGS: -lhilog_ndk.z
#include <stdlib.h>
#include <hilog/log.h>
static void tsnet_hilog(const char *msg) {
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x5253, "TSNET", "%{public}s", msg);
}
*/
import "C"

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"runtime/debug"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unsafe"

	_ "golang.org/x/crypto/x509roots/fallback"
	"tailscale.com/hostinfo"
	"tailscale.com/ipn"
	"tailscale.com/net/dnscache"
	"tailscale.com/net/netmon"
	"tailscale.com/net/netns"
	"tailscale.com/tsnet"
)

type deviceItem struct {
	ID                string   `json:"id"`
	Name              string   `json:"name"`
	Hostname          string   `json:"hostname"`
	OS                string   `json:"os"`
	IPv4              string   `json:"ipv4"`
	IPv6              string   `json:"ipv6"`
	Tags              []string `json:"tags"`
	Online            bool     `json:"online"`
	LastSeen          string   `json:"last_seen"`
	Expires           string   `json:"expires"`
	KeyExpiryDisabled bool     `json:"key_expiry_disabled"`
	ClientVersion     string   `json:"client_version"`
}

type statusPayload struct {
	OK        bool         `json:"ok"`
	Running   bool         `json:"running"`
	State     string       `json:"state"`
	AuthURL   string       `json:"auth_url"`
	LocalIP   string       `json:"local_ip"`
	SelfName  string       `json:"self_name"`
	Account   string       `json:"account"`
	Tailnet   string       `json:"tailnet"`
	SocksPort int          `json:"socks_port"`
	Error     string       `json:"error"`
	Devices   []deviceItem `json:"devices"`
}

var (
	mu          sync.Mutex
	srv         *tsnet.Server
	socksLn     net.Listener
	socksPort   int
	stateDir    string
	watchCancel context.CancelFunc
	lastAuthURL string
	lastState        string = "Stopped"
	lastErr          string
	lastRebindUnixMs atomic.Int64
)

func init() {
	// HarmonyOS sandboxes may deny /etc/resolv.conf; provide a resilient fallback
	// DNS dialer if the default Go resolver is used.
	net.DefaultResolver = &net.Resolver{
		PreferGo: true,
		Dial: func(ctx context.Context, network, address string) (net.Conn, error) {
			d := &net.Dialer{Timeout: 4 * time.Second}
			if address != "" && !strings.HasPrefix(address, "127.") && !strings.HasPrefix(address, "[::1]") {
				if c, err := d.DialContext(ctx, network, address); err == nil {
					return c, nil
				}
			}
			for _, dns := range []string{"223.5.5.5:53", "119.29.29.29:53", "1.1.1.1:53", "8.8.8.8:53"} {
				if c, err := d.DialContext(ctx, "udp", dns); err == nil {
					return c, nil
				}
			}
			return d.DialContext(ctx, network, address)
		},
	}
	// Userspace tsnet has no system TUN routing loop; disabling netns avoids
	// HarmonyOS binding outbound sockets to "lo" when default route lookup fails.
	netns.SetEnabled(false)
	dnscache.Get().Forward = net.DefaultResolver
	netmon.RegisterInterfaceGetter(ohosGetInterfaces)
	// Disable magicsock's Linux recvmmsg/sendmmsg batching (matching Android) so
	// RebindingUDPConn uses net.UDPConn (*net.OpError), allowing our net.go
	// OpError.Temporary() overlay to catch HongMeng's ECONNABORTED on UDP reads.
	hostinfo.SetOSVersion("2.0-ohos")
}

func probeOutboundIP(network string, targets []string) net.IP {
	for _, dst := range targets {
		c, err := net.DialTimeout(network, dst, 500*time.Millisecond)
		if err != nil {
			continue
		}
		addr, _ := c.LocalAddr().(*net.UDPAddr)
		_ = c.Close()
		if addr != nil && addr.IP != nil && !addr.IP.IsUnspecified() {
			return addr.IP
		}
	}
	return nil
}

// HarmonyOS NEXT sandboxes deny AF_NETLINK (netlinkrib); fall back to
// synthesizing loopback + outbound interface addresses via UDP route lookups.
func ohosGetInterfaces() ([]netmon.Interface, error) {
	if ifs, err := net.Interfaces(); err == nil {
		out := make([]netmon.Interface, 0, len(ifs))
		ok := true
		for i := range ifs {
			addrs, aerr := ifs[i].Addrs()
			if aerr != nil {
				ok = false
				break
			}
			out = append(out, netmon.Interface{
				Interface: &ifs[i],
				AltAddrs:  addrs,
			})
		}
		if ok {
			return out, nil
		}
	}
	out := []netmon.Interface{
		{
			Interface: &net.Interface{
				Index: 1,
				MTU:   65536,
				Name:  "lo",
				Flags: net.FlagUp | net.FlagLoopback | net.FlagRunning,
			},
			AltAddrs: []net.Addr{
				&net.IPNet{IP: net.IPv4(127, 0, 0, 1), Mask: net.CIDRMask(8, 32)},
			},
		},
	}
	var addrs []net.Addr
	if ip4 := probeOutboundIP("udp4", []string{"223.5.5.5:53", "1.1.1.1:53"}); ip4 != nil {
		if v4 := ip4.To4(); v4 != nil {
			addrs = append(addrs, &net.IPNet{IP: v4, Mask: net.CIDRMask(24, 32)})
		}
	}
	if ip6 := probeOutboundIP("udp6", []string{"[2400:3200::1]:53", "[2606:4700:4700::1111]:53"}); ip6 != nil {
		if v6 := ip6.To16(); v6 != nil && v6.To4() == nil && v6.IsGlobalUnicast() {
			addrs = append(addrs, &net.IPNet{IP: v6, Mask: net.CIDRMask(64, 128)})
		}
	}
	if len(addrs) > 0 {
		out = append(out, netmon.Interface{
			Interface: &net.Interface{
				Index: 2,
				MTU:   1500,
				Name:  "wlan0",
				Flags: net.FlagUp | net.FlagBroadcast | net.FlagMulticast | net.FlagRunning,
			},
			AltAddrs: addrs,
		})
	}
	return out, nil
}

func toCJSON(v any) *C.char {
	b, err := json.Marshal(v)
	if err != nil {
		return C.CString(`{"ok":false,"state":"Stopped","error":"marshal failed","devices":[]}`)
	}
	return C.CString(string(b))
}

func triggerRebindAsync() {
	now := time.Now().UnixMilli()
	prev := lastRebindUnixMs.Load()
	if now-prev < 3000 || !lastRebindUnixMs.CompareAndSwap(prev, now) {
		return
	}
	go func() {
		mu.Lock()
		s := srv
		mu.Unlock()
		if s == nil {
			return
		}
		lc, err := s.LocalClient()
		if err != nil {
			return
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = lc.DebugAction(ctx, "rebind")
		_ = lc.DebugAction(ctx, "restun")
	}()
}

func tsLogf(format string, args ...any) {
	msg := fmt.Sprintf(format, args...)
	if len(msg) > 512 {
		msg = msg[:512]
	}
	cs := C.CString(msg)
	C.tsnet_hilog(cs)
	C.free(unsafe.Pointer(cs))
	if strings.Contains(msg, "recvfrom: software caused connection abort") {
		triggerRebindAsync()
	}
}

func stopLocked() {
	if watchCancel != nil {
		watchCancel()
		watchCancel = nil
	}
	if socksLn != nil {
		_ = socksLn.Close()
		socksLn = nil
	}
	socksPort = 0
	if srv != nil {
		old := srv
		srv = nil
		done := make(chan struct{})
		go func(s *tsnet.Server) {
			_ = s.Close()
			close(done)
		}(old)
		select {
		case <-done:
		case <-time.After(3 * time.Second):
		}
	}
	lastAuthURL = ""
	lastState = "Stopped"
}

func startSocksLocked(s *tsnet.Server) (int, error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return 0, err
	}
	socksLn = ln
	port := ln.Addr().(*net.TCPAddr).Port
	socksPort = port
	go serveSocks(ln, s)
	return port, nil
}

func serveSocks(ln net.Listener, s *tsnet.Server) {
	for {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		go handleSocksConn(conn, s)
	}
}

func handleSocksConn(conn net.Conn, s *tsnet.Server) {
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(15 * time.Second))

	hdr := make([]byte, 2)
	if _, err := io.ReadFull(conn, hdr); err != nil || hdr[0] != 5 {
		return
	}
	methods := make([]byte, int(hdr[1]))
	if _, err := io.ReadFull(conn, methods); err != nil {
		return
	}
	if _, err := conn.Write([]byte{5, 0}); err != nil {
		return
	}

	req := make([]byte, 4)
	if _, err := io.ReadFull(conn, req); err != nil || req[0] != 5 || req[1] != 1 {
		_, _ = conn.Write([]byte{5, 7, 0, 1, 0, 0, 0, 0, 0, 0})
		return
	}

	var host string
	switch req[3] {
	case 1:
		addr := make([]byte, 4)
		if _, err := io.ReadFull(conn, addr); err != nil {
			return
		}
		host = net.IP(addr).String()
	case 3:
		lenBuf := make([]byte, 1)
		if _, err := io.ReadFull(conn, lenBuf); err != nil {
			return
		}
		dom := make([]byte, int(lenBuf[0]))
		if _, err := io.ReadFull(conn, dom); err != nil {
			return
		}
		host = string(dom)
	case 4:
		addr := make([]byte, 16)
		if _, err := io.ReadFull(conn, addr); err != nil {
			return
		}
		host = net.IP(addr).String()
	default:
		_, _ = conn.Write([]byte{5, 8, 0, 1, 0, 0, 0, 0, 0, 0})
		return
	}

	portBuf := make([]byte, 2)
	if _, err := io.ReadFull(conn, portBuf); err != nil {
		return
	}
	port := binary.BigEndian.Uint16(portBuf)
	target := net.JoinHostPort(host, fmt.Sprintf("%d", port))

	_ = conn.SetDeadline(time.Time{})
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	remote, err := s.Dial(ctx, "tcp", target)
	cancel()
	if err != nil {
		_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
		_, _ = conn.Write([]byte{5, 4, 0, 1, 0, 0, 0, 0, 0, 0})
		return
	}
	defer remote.Close()

	_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	if _, err := conn.Write([]byte{5, 0, 0, 1, 0, 0, 0, 0, 0, 0}); err != nil {
		return
	}
	_ = conn.SetWriteDeadline(time.Time{})

	done := make(chan struct{}, 2)
	go func() {
		_, _ = io.Copy(remote, conn)
		done <- struct{}{}
	}()
	go func() {
		_, _ = io.Copy(conn, remote)
		done <- struct{}{}
	}()
	<-done
}

func watchIPN(ctx context.Context, s *tsnet.Server) {
	lc, err := s.LocalClient()
	if err != nil {
		mu.Lock()
		lastErr = err.Error()
		mu.Unlock()
		return
	}
	watcher, err := lc.WatchIPNBus(ctx, ipn.NotifyInitialState|ipn.NotifyNoPrivateKeys)
	if err != nil {
		mu.Lock()
		lastErr = err.Error()
		mu.Unlock()
		return
	}
	defer watcher.Close()
	for {
		n, err := watcher.Next()
		if err != nil {
			if !errors.Is(err, context.Canceled) {
				mu.Lock()
				lastErr = err.Error()
				mu.Unlock()
			}
			return
		}
		var stateLog, urlLog, errLog string
		mu.Lock()
		if n.State != nil {
			stateStr := n.State.String()
			if *n.State == ipn.NoState {
				stateStr = "Starting"
			}
			lastState = stateStr
			stateLog = stateStr
			if *n.State == ipn.Running {
				lastAuthURL = ""
				lastErr = ""
			}
		}
		if n.BrowseToURL != nil && *n.BrowseToURL != "" {
			lastAuthURL = *n.BrowseToURL
			urlLog = lastAuthURL
		}
		if n.ErrMessage != nil && *n.ErrMessage != "" {
			lastErr = *n.ErrMessage
			errLog = lastErr
		}
		mu.Unlock()
		if stateLog != "" {
			tsLogf("watchIPN state=%s", stateLog)
		}
		if urlLog != "" {
			tsLogf("watchIPN browseToURL=%s", urlLog)
		}
		if errLog != "" {
			tsLogf("watchIPN err=%s", errLog)
		}
	}
}

func buildStatusLocked() statusPayload {
	out := statusPayload{
		OK:        true,
		Running:   false,
		State:     lastState,
		AuthURL:   lastAuthURL,
		SocksPort: socksPort,
		Error:     lastErr,
		Devices:   []deviceItem{},
	}
	if srv == nil {
		out.State = "Stopped"
		return out
	}
	lc, err := srv.LocalClient()
	if err != nil {
		out.Error = err.Error()
		return out
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	st, err := lc.Status(ctx)
	cancel()
	if err != nil {
		out.Error = err.Error()
		return out
	}
	if st.BackendState == "" || st.BackendState == "NoState" {
		out.State = "Starting"
		lastState = "Starting"
	} else {
		out.State = st.BackendState
		lastState = st.BackendState
	}
	if st.AuthURL != "" {
		out.AuthURL = st.AuthURL
		lastAuthURL = st.AuthURL
	}
	out.Running = st.BackendState == "Running"
	if out.Running {
		out.AuthURL = ""
		out.Error = ""
		lastAuthURL = ""
		lastErr = ""
	} else if out.State == "NeedsLogin" && out.AuthURL == "" && out.Error == "" && len(st.Health) > 0 {
		for _, h := range st.Health {
			if !strings.Contains(h, "Tailscale is starting") {
				out.Error = h
				break
			}
		}
	}
	if st.CurrentTailnet != nil {
		out.Tailnet = st.CurrentTailnet.Name
	}
	if st.Self != nil {
		out.SelfName = st.Self.HostName
		for _, ip := range st.Self.TailscaleIPs {
			if ip.Is4() {
				out.LocalIP = ip.String()
				break
			}
		}
		if st.User != nil {
			if up, ok := st.User[st.Self.UserID]; ok {
				if up.LoginName != "" {
					out.Account = up.LoginName
				} else {
					out.Account = up.DisplayName
				}
			}
		}
	}
	for _, peer := range st.Peer {
		if peer == nil {
			continue
		}
		var ipv4, ipv6 string
		for _, ip := range peer.TailscaleIPs {
			if ip.Is4() && ipv4 == "" {
				ipv4 = ip.String()
			} else if ip.Is6() && ipv6 == "" {
				ipv6 = ip.String()
			}
		}
		if ipv4 == "" && ipv6 == "" {
			continue
		}
		name := strings.TrimSuffix(peer.DNSName, ".")
		host := peer.HostName
		if host == "" {
			host = name
		}
		tags := []string{}
		if peer.Tags != nil {
			for i := 0; i < peer.Tags.Len(); i++ {
				tags = append(tags, peer.Tags.At(i))
			}
		}
		lastSeen := ""
		if !peer.LastSeen.IsZero() {
			lastSeen = peer.LastSeen.UTC().Format(time.RFC3339)
		}
		out.Devices = append(out.Devices, deviceItem{
			ID:                string(peer.ID),
			Name:              name,
			Hostname:          host,
			OS:                peer.OS,
			IPv4:              ipv4,
			IPv6:              ipv6,
			Tags:              tags,
			Online:            peer.Online,
			LastSeen:          lastSeen,
			KeyExpiryDisabled: peer.KeyExpiry.IsZero(),
		})
	}
	sort.Slice(out.Devices, func(i, j int) bool {
		a, b := out.Devices[i], out.Devices[j]
		if a.Online != b.Online {
			return a.Online
		}
		ah, bh := strings.ToLower(a.Hostname), strings.ToLower(b.Hostname)
		if ah != bh {
			return ah < bh
		}
		if a.IPv4 != b.IPv4 {
			return a.IPv4 < b.IPv4
		}
		return a.IPv6 < b.IPv6
	})
	return out
}

func trimStack(s string, maxLines int) string {
	lines := strings.Split(s, "\n")
	var out []string
	for _, ln := range lines {
		if strings.TrimSpace(ln) == "" {
			continue
		}
		out = append(out, ln)
		if len(out) >= maxLines {
			break
		}
	}
	return strings.Join(out, "\n")
}

//export tsnet_start
func tsnet_start(cDir *C.char, cHostname *C.char, cAuthKey *C.char, cControlURL *C.char) (ret *C.char) {
	defer func() {
		if r := recover(); r != nil {
			msg := fmt.Sprintf("tsnet panic: %v\n%s", r, trimStack(string(debug.Stack()), 6))
			mu.Lock()
			lastErr = msg
			lastState = "Stopped"
			mu.Unlock()
			ret = toCJSON(statusPayload{
				OK:      false,
				State:   "Stopped",
				Error:   msg,
				Devices: []deviceItem{},
			})
		}
	}()
	dir := strings.TrimSpace(C.GoString(cDir))
	hostname := strings.TrimSpace(C.GoString(cHostname))
	authKey := strings.TrimSpace(C.GoString(cAuthKey))
	controlURL := strings.TrimSpace(C.GoString(cControlURL))
	if hostname == "" {
		hostname = "miragedesk-ohos"
	}

	mu.Lock()
	defer mu.Unlock()

	if dir != "" {
		cacheDir := filepath.Join(dir, "cache")
		cfgDir := filepath.Join(dir, "config")
		tmpDir := filepath.Join(dir, "tmp")
		_ = os.MkdirAll(dir, 0700)
		_ = os.MkdirAll(cacheDir, 0700)
		_ = os.MkdirAll(cfgDir, 0700)
		_ = os.MkdirAll(tmpDir, 0700)
		_ = os.Setenv("XDG_CACHE_HOME", cacheDir)
		_ = os.Setenv("XDG_CONFIG_HOME", cfgDir)
		_ = os.Setenv("STATE_DIRECTORY", dir)
		_ = os.Setenv("TS_LOGS_DIR", dir)
		_ = os.Setenv("TMPDIR", tmpDir)
		stateDir = dir
	}

	if srv != nil && authKey == "" && (controlURL == "" || srv.ControlURL == controlURL) {
		return toCJSON(buildStatusLocked())
	}

	stopLocked()
	lastErr = ""
	lastState = "Starting"

	s := &tsnet.Server{
		Dir:        stateDir,
		Hostname:   hostname,
		AuthKey:    authKey,
		ControlURL: controlURL,
		Logf:       tsLogf,
	}
	if err := s.Start(); err != nil {
		lastErr = err.Error()
		lastState = "Stopped"
		return toCJSON(statusPayload{
			OK:      false,
			State:   "Stopped",
			Error:   err.Error(),
			Devices: []deviceItem{},
		})
	}
	port, err := startSocksLocked(s)
	if err != nil {
		_ = s.Close()
		lastErr = err.Error()
		lastState = "Stopped"
		return toCJSON(statusPayload{
			OK:      false,
			State:   "Stopped",
			Error:   err.Error(),
			Devices: []deviceItem{},
		})
	}
	srv = s
	socksPort = port

	ctx, cancel := context.WithCancel(context.Background())
	watchCancel = cancel
	go watchIPN(ctx, s)

	return toCJSON(buildStatusLocked())
}

//export tsnet_status
func tsnet_status() *C.char {
	mu.Lock()
	defer mu.Unlock()
	return toCJSON(buildStatusLocked())
}

//export tsnet_stop
func tsnet_stop() *C.char {
	mu.Lock()
	defer mu.Unlock()
	stopLocked()
	return toCJSON(statusPayload{
		OK:      true,
		Running: false,
		State:   "Stopped",
		Devices: []deviceItem{},
	})
}

//export tsnet_logout
func tsnet_logout() *C.char {
	mu.Lock()
	defer mu.Unlock()
	if srv != nil {
		if lc, err := srv.LocalClient(); err == nil {
			ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
			_ = lc.Logout(ctx)
			cancel()
		}
	}
	dir := stateDir
	if dir == "" {
		if home := strings.TrimSpace(os.Getenv("HOME")); home != "" {
			dir = filepath.Join(home, "tsnet")
		}
	}
	stopLocked()
	if dir != "" {
		_ = os.RemoveAll(dir)
		_ = os.MkdirAll(dir, 0700)
	}
	return toCJSON(statusPayload{
		OK:      true,
		Running: false,
		State:   "Stopped",
		Devices: []deviceItem{},
	})
}

//export tsnet_free
func tsnet_free(p *C.char) {
	if p != nil {
		C.free(unsafe.Pointer(p))
	}
}

func main() {}

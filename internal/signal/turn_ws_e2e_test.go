package signal

import (
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pepedd864/open-remote/internal/rtc"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pepedd864/open-remote/internal/turnrelay"
	"github.com/pion/webrtc/v4"
)

func countingMiddleware(next http.Handler, counter *atomic.Int32) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/turn-ws" {
			counter.Add(1)
		}
		next.ServeHTTP(w, r)
	})
}

func TestTurnWSTunnelCarriesWebRTCPeerConnection(t *testing.T) {
	secret := "0123456789abcdef0123456789abcdef"
	var relay *turnrelay.Relay
	var lastErr error
	for base := 23480; base < 23520; base += 2 {
		relay, lastErr = turnrelay.Open(turnrelay.Config{
			Listen:    fmt.Sprintf("127.0.0.1:%d", base),
			RelayBind: "0.0.0.0",
			PublicIP:  net.ParseIP("8.8.8.8"),
			MinPort:   uint16(base + 1),
			MaxPort:   uint16(base + 60),
			Secret:    secret,
			TCP:       true,
		})
		if lastErr == nil {
			break
		}
	}
	if lastErr != nil {
		t.Fatalf("open turn relay: %v", lastErr)
	}
	defer relay.Close()

	turnPort := relay.Addr.(*net.UDPAddr).Port
	target := fmt.Sprintf("127.0.0.1:%d", turnPort)

	store := accountsForTest(t)
	if err := store.register(Credentials{User: "tunnel@example.com", Password: "Passw0rd123"}); err != nil {
		t.Fatal(err)
	}
	session, err := store.createSession("tunnel@example.com", nil, "")
	if err != nil {
		t.Fatal(err)
	}

	handler := NewServer(ServerConfig{
		Accounts:         store,
		TurnTunnelTarget: target,
	})
	// Mount under /or to also prove sub-path origins work end-to-end.
	var tunnelsOpened atomic.Int32
	httpSrv := httptest.NewServer(http.StripPrefix("/or", countingMiddleware(handler, &tunnelsOpened)))
	defer httpSrv.Close()

	iceList := []sigproto.ICEServer{{
		URLs:       []string{fmt.Sprintf("turn:127.0.0.1:%d?transport=tcp", turnPort)},
		Username:   "u",
		Credential: "p",
	}}
	user, pass := turnrelay.Credentials(secret, time.Now().Add(time.Hour))
	iceList[0].Username = user
	iceList[0].Credential = pass

	if !rtc.NeedsTurnWSTunnel(iceList) {
		t.Fatal("NeedsTurnWSTunnel should be true for loopback TCP TURN URL")
	}

	makePeer := func() (*webrtc.PeerConnection, error) {
		se := webrtc.SettingEngine{}
		d, err := rtc.TurnWSDialer(httpSrv.URL+"/or", session.Token)
		if err != nil {
			return nil, err
		}
		se.SetICEProxyDialer(d)
		api := webrtc.NewAPI(webrtc.WithSettingEngine(se))
		return api.NewPeerConnection(webrtc.Configuration{
			ICEServers:         []webrtc.ICEServer{{URLs: iceList[0].URLs, Username: user, Credential: pass}},
			ICETransportPolicy: webrtc.ICETransportPolicyRelay,
		})
	}

	offerPC, err := makePeer()
	if err != nil {
		t.Fatal(err)
	}
	defer offerPC.Close()
	answerPC, err := makePeer()
	if err != nil {
		t.Fatal(err)
	}
	defer answerPC.Close()

	received := make(chan string, 1)
	answerPC.OnDataChannel(func(dc *webrtc.DataChannel) {
		dc.OnMessage(func(msg webrtc.DataChannelMessage) {
			received <- string(msg.Data)
		})
	})
	dc, err := offerPC.CreateDataChannel("probe", nil)
	if err != nil {
		t.Fatal(err)
	}
	offerReady := webrtc.GatheringCompletePromise(offerPC)
	answerReady := webrtc.GatheringCompletePromise(answerPC)

	offer, err := offerPC.CreateOffer(nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := offerPC.SetLocalDescription(offer); err != nil {
		t.Fatal(err)
	}
	<-offerReady
	if err := answerPC.SetRemoteDescription(*offerPC.LocalDescription()); err != nil {
		t.Fatal(err)
	}
	answer, err := answerPC.CreateAnswer(nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := answerPC.SetLocalDescription(answer); err != nil {
		t.Fatal(err)
	}
	<-answerReady
	if err := offerPC.SetRemoteDescription(*answerPC.LocalDescription()); err != nil {
		t.Fatal(err)
	}

	connected := make(chan struct{}, 1)
	offerPC.OnConnectionStateChange(func(s webrtc.PeerConnectionState) {
		if s == webrtc.PeerConnectionStateConnected {
			select {
			case connected <- struct{}{}:
			default:
			}
		}
	})

	select {
	case <-connected:
	case <-time.After(15 * time.Second):
		t.Fatal("timed out waiting for WebRTC connection over TURN WS tunnel")
	}

	go func() {
		for i := 0; i < 20; i++ {
			_ = dc.SendText("media-payload-over-turn-ws")
			time.Sleep(100 * time.Millisecond)
		}
	}()
	select {
	case got := <-received:
		if got != "media-payload-over-turn-ws" {
			t.Fatalf("unexpected payload: %q", got)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("timed out waiting for data channel message")
	}
	if tunnelsOpened.Load() < 2 {
		t.Fatalf("expected at least 2 WebSocket tunnels to be opened, got %d", tunnelsOpened.Load())
	}
	t.Logf("SUCCESS: WebRTC relay connection established and data exchanged over %d WebSocket TURN tunnels (origin path with subpath works too)", tunnelsOpened.Load())
}

package client

import "testing"

func TestEndpointSupportsSubPathPrefix(t *testing.T) {
	got, err := Endpoint("https://enheng.shenzhuo.vip/or/", "controller")
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	want := "wss://enheng.shenzhuo.vip/or/api/controller"
	if got != want {
		t.Fatalf("got %s, want %s", got, want)
	}
	rootGot, err := Endpoint("https://enheng.shenzhuo.vip", "host")
	if err != nil || rootGot != "wss://enheng.shenzhuo.vip/api/host" {
		t.Fatalf("root origin broken: %s err=%v", rootGot, err)
	}
}

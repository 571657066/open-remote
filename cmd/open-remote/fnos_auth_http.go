package main

import (
	"context"
	"crypto/tls"
	"net/http"
	"time"
)

func newVerifyRequest(ctx context.Context, origin, cookie string) (*http.Request, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, origin+"/app/token", nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Cookie", cookie)
	return req, nil
}

func newVerifyClient() *http.Client {
	tr := http.DefaultTransport.(*http.Transport).Clone()
	tr.TLSClientConfig = &tls.Config{InsecureSkipVerify: true} // #nosec G402 -- self-hosted fnOS cert
	return &http.Client{Transport: tr, Timeout: 10 * time.Second}
}

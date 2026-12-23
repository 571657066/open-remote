// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"github.com/pion/interceptor"
	"github.com/pion/interceptor/pkg/nack"
	"github.com/pion/rtp"
	"github.com/pion/webrtc/v4"
)

// Pion records only dispatched media on the bounded sender. Its repair
// writer feeds back into the same pacer, so repairs also get departure TWCC.
type senderRepairRedirect struct {
	interceptor.NoOp
	pacer *senderPacer
}

func (r *senderRepairRedirect) BindLocalStream(_ *interceptor.StreamInfo, writer interceptor.RTPWriter) interceptor.RTPWriter {
	return interceptor.RTPWriterFunc(func(h *rtp.Header, p []byte, attrs interceptor.Attributes) (int, error) {
		if departed, _ := attrs.Get(senderDepartureKey{}).(bool); departed {
			return writer.Write(h, p, attrs)
		}
		return r.pacer.Write(h, p, attrs)
	})
}

func (r *senderRepairRedirect) NewInterceptor(string) (interceptor.Interceptor, error) { return r, nil }

type pacedNackFactory struct{ interceptor.Factory }
type pacedNackResponder struct{ interceptor.Interceptor }

func (f pacedNackFactory) NewInterceptor(id string) (interceptor.Interceptor, error) {
	responder, err := f.Factory.NewInterceptor(id)
	if err != nil {
		return nil, err
	}
	return pacedNackResponder{responder}, nil
}

func (n pacedNackResponder) BindLocalStream(info *interceptor.StreamInfo, writer interceptor.RTPWriter) interceptor.RTPWriter {
	buffered := n.Interceptor.BindLocalStream(info, writer)
	return interceptor.RTPWriterFunc(func(h *rtp.Header, p []byte, attrs interceptor.Attributes) (int, error) {
		if original, _ := attrs.Get(senderOriginalKey{}).(bool); !original {
			// A legacy same-SSRC repair must not replace the original in history.
			return writer.Write(h, p, attrs)
		}
		return buffered.Write(h, p, attrs)
	})
}

func configurePacedNACK(engine *webrtc.MediaEngine, registry *interceptor.Registry, pacer *senderPacer, history uint16) error {
	responder, err := nack.NewResponderInterceptor(nack.ResponderSize(history))
	if err != nil {
		return err
	}
	generator, err := nack.NewGeneratorInterceptor()
	if err != nil {
		return err
	}
	engine.RegisterFeedback(webrtc.RTCPFeedback{Type: "nack"}, webrtc.RTPCodecTypeVideo)
	engine.RegisterFeedback(webrtc.RTCPFeedback{Type: "nack", Parameter: "pli"}, webrtc.RTPCodecTypeVideo)
	registry.Add(&senderRepairRedirect{pacer: pacer})
	registry.Add(pacedNackFactory{responder})
	registry.Add(generator)
	return nil
}

func configurePacedReports(engine *webrtc.MediaEngine, registry *interceptor.Registry) error {
	if err := webrtc.ConfigureRTCPReports(registry); err != nil {
		return err
	}
	if err := webrtc.ConfigureSimulcastExtensionHeaders(engine); err != nil {
		return err
	}
	if err := webrtc.ConfigureStatsInterceptor(registry); err != nil {
		return err
	}
	return webrtc.ConfigureTWCCSender(engine, registry)
}

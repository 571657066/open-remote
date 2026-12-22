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

const dialStages = {
  'dial_start',
  'dial_won',
  'dial_timeout',
  'socket_bound',
  'bind_failed',
  'dns_start',
  'dns_ready',
  'dns_cached',
  'dns_failed',
  'tcp_start',
  'tcp_ready',
  'tcp_failed',
  'tls_start',
  'tls_ready',
  'tls_failed',
  'upgrade_response',
};
const connectionStages = {
  ...dialStages,
  'wifi_preconnect',
  'preconnected',
  'default_validated',
  'default_unvalidated',
  'default_unknown',
  'gather_start',
  'gather_complete',
  'relay_candidate',
  'ice_checking',
  'ice_connected',
  'dtls_start',
  'dtls_ready',
  'host_gather_duration',
  'host_relay_duration',
  'wifi_link_up',
  'wifi_validated',
  'network_available',
  'network_callback',
  'dns_configured',
  'dns_literal',
  'signal_start',
  'signal_ready',
  'signal_reused',
  'signal_failed',
  'request_sent',
  'host_registering',
  'waiting',
  'accepted',
  'offer_received',
  'answer_sent',
  'peer_connected',
  'first_encoded_frame_received',
  'initial_candidates_staged',
  'trickle_enabled',
  'legacy_rejoin_timeout',
  'ice_recovery_timeout',
  'handoff_invalid_answer',
  'handoff_pending_change',
  'handoff_silent_prepare',
  'handoff_gather',
  'handoff_gathered',
  'handoff_resumed',
  'handoff_answer',
  'handoff_fallback',
  'handoff_offer_failed',
  'handoff_dial_failed',
  'handoff_send_failed',
  'handoff_ack_failed',
  'handoff_deadline',
  'rebuild',
  'ice_restart',
  'restart_offer',
  'ice_restored',
  'session_ended',
  'session_error',
};

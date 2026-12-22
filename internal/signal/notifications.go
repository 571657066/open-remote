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

package signal

import (
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

const (
	maxServerNotifications   = 50
	maxNotificationTitleRune = 80
	maxNotificationBodyRune  = 2000
	maxNotificationURLBytes  = 512
	maxNotificationLabelRune = 40
)

var notificationIDRule = regexp.MustCompile(`^[a-f0-9]{16}$`)

// ServerNotification is a server-wide announcement pushed by an administrator
// to all signed-in users on this signal server.
type ServerNotification struct {
	ID        string `json:"id"`
	Category  string `json:"category,omitempty"` // notice, maintenance, update, event
	Title     string `json:"title"`
	Body      string `json:"body"`
	URL       string `json:"url,omitempty"`
	LinkLabel string `json:"linkLabel,omitempty"`
	CreatedAt int64  `json:"createdAt"`
	Author    string `json:"author,omitempty"`
}

func (s *AccountStore) notificationsPath() string {
	return filepath.Join(s.directory, "notifications.json")
}

func (s *AccountStore) readNotificationsLocked() ([]ServerNotification, error) {
	var list []ServerNotification
	err := readJSON(s.notificationsPath(), &list)
	if os.IsNotExist(err) {
		return []ServerNotification{}, nil
	}
	if err != nil {
		return nil, err
	}
	if list == nil {
		return []ServerNotification{}, nil
	}
	return list, nil
}

func (s *AccountStore) listNotifications(includeAuthor bool) ([]ServerNotification, error) {
	s.notifyMu.Lock()
	list, err := s.readNotificationsLocked()
	s.notifyMu.Unlock()
	if err != nil {
		return nil, err
	}
	out := make([]ServerNotification, len(list))
	for i, n := range list {
		if !includeAuthor {
			n.Author = ""
		}
		out[i] = n
	}
	return out, nil
}

func (s *AccountStore) addNotification(category, title, body, linkURL, linkLabel, author string) (ServerNotification, error) {
	id, err := randomHex(8)
	if err != nil {
		return ServerNotification{}, err
	}
	item := ServerNotification{
		ID:        id,
		Category:  category,
		Title:     title,
		Body:      body,
		URL:       linkURL,
		LinkLabel: linkLabel,
		CreatedAt: time.Now().Unix(),
		Author:    author,
	}
	s.notifyMu.Lock()
	defer s.notifyMu.Unlock()
	list, err := s.readNotificationsLocked()
	if err != nil {
		return ServerNotification{}, err
	}
	next := make([]ServerNotification, 0, min(len(list)+1, maxServerNotifications))
	next = append(next, item)
	for _, existing := range list {
		if len(next) >= maxServerNotifications {
			break
		}
		next = append(next, existing)
	}
	if err := atomicJSON(s.notificationsPath(), next); err != nil {
		return ServerNotification{}, err
	}
	return item, nil
}

func (s *AccountStore) deleteNotification(id string) (bool, error) {
	s.notifyMu.Lock()
	defer s.notifyMu.Unlock()
	list, err := s.readNotificationsLocked()
	if err != nil {
		return false, err
	}
	next := make([]ServerNotification, 0, len(list))
	found := false
	for _, item := range list {
		if item.ID == id {
			found = true
			continue
		}
		next = append(next, item)
	}
	if !found {
		return false, nil
	}
	if err := atomicJSON(s.notificationsPath(), next); err != nil {
		return false, err
	}
	return true, nil
}

func cleanNotificationTitle(raw string) (string, bool) {
	text := strings.TrimSpace(raw)
	n := utf8.RuneCountInString(text)
	if n == 0 || n > maxNotificationTitleRune {
		return "", false
	}
	for _, r := range text {
		if unicode.IsControl(r) {
			return "", false
		}
	}
	return text, true
}

func cleanNotificationCategory(raw string) string {
	switch strings.TrimSpace(strings.ToLower(raw)) {
	case "maintenance", "update", "event":
		return strings.TrimSpace(strings.ToLower(raw))
	default:
		return "notice"
	}
}

func cleanNotificationURL(raw string) (string, bool) {
	text := strings.TrimSpace(raw)
	if text == "" {
		return "", true
	}
	if len(text) > maxNotificationURLBytes {
		return "", false
	}
	for _, r := range text {
		if unicode.IsControl(r) || unicode.IsSpace(r) {
			return "", false
		}
	}
	lower := strings.ToLower(text)
	if !strings.HasPrefix(lower, "https://") && !strings.HasPrefix(lower, "http://") {
		return "", false
	}
	return text, true
}

func cleanNotificationLinkLabel(raw string) (string, bool) {
	text := strings.TrimSpace(raw)
	if text == "" {
		return "", true
	}
	if utf8.RuneCountInString(text) > maxNotificationLabelRune {
		return "", false
	}
	for _, r := range text {
		if unicode.IsControl(r) {
			return "", false
		}
	}
	return text, true
}

func cleanNotificationBody(raw string) (string, bool) {
	text := strings.TrimSpace(strings.ReplaceAll(raw, "\r\n", "\n"))
	n := utf8.RuneCountInString(text)
	if n == 0 || n > maxNotificationBodyRune {
		return "", false
	}
	for _, r := range text {
		if unicode.IsControl(r) && r != '\n' && r != '\t' {
			return "", false
		}
	}
	return text, true
}

// notificationsChanged wakes every online controller presence connection and
// browser watcher across all accounts on this server.
func (b *broker) notificationsChanged() {
	b.mu.Lock()
	defer b.mu.Unlock()
	for _, entry := range b.devices {
		if entry.controllerOnly && entry.notifications != nil {
			select {
			case entry.notifications <- struct{}{}:
			default:
			}
		}
	}
	for w := range b.watchers {
		if w.notifications != nil {
			select {
			case w.notifications <- struct{}{}:
			default:
			}
		}
	}
}

func (b *broker) accountNotifications(w http.ResponseWriter, r *http.Request) {
	if b.config.Accounts == nil {
		accountError(w, 404, "服务器未启用账号功能")
		return
	}
	if _, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization")); !ok {
		accountError(w, 401, "请重新登录")
		return
	}
	list, err := b.config.Accounts.listNotifications(false)
	if err != nil {
		accountError(w, 503, "无法读取系统通知")
		return
	}
	writeJSON(w, 200, list)
}

func (b *broker) adminNotifications(w http.ResponseWriter, _ *http.Request, _ identity) {
	list, err := b.config.Accounts.listNotifications(true)
	if err != nil {
		accountError(w, 503, "无法读取系统通知")
		return
	}
	writeJSON(w, 200, list)
}

func (b *broker) adminCreateNotification(w http.ResponseWriter, r *http.Request, id identity) {
	var body struct {
		Category  string `json:"category"`
		Title     string `json:"title"`
		Body      string `json:"body"`
		URL       string `json:"url"`
		LinkLabel string `json:"linkLabel"`
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10))
	if err := dec.Decode(&body); err != nil {
		accountError(w, 400, "请求格式无效")
		return
	}
	category := cleanNotificationCategory(body.Category)
	title, ok := cleanNotificationTitle(body.Title)
	if !ok {
		accountError(w, 400, "标题不能为空且不超过 80 字")
		return
	}
	content, ok := cleanNotificationBody(body.Body)
	if !ok {
		accountError(w, 400, "内容不能为空且不超过 2000 字")
		return
	}
	linkURL, ok := cleanNotificationURL(body.URL)
	if !ok {
		accountError(w, 400, "链接格式无效（需以 http:// 或 https:// 开头）")
		return
	}
	linkLabel, ok := cleanNotificationLinkLabel(body.LinkLabel)
	if !ok {
		accountError(w, 400, "链接按钮文字不超过 40 字")
		return
	}
	created, err := b.config.Accounts.addNotification(category, title, content, linkURL, linkLabel, id.User)
	if err != nil {
		accountError(w, 503, "保存通知失败")
		return
	}
	b.config.Accounts.audit(AuditEvent{
		Type:   "admin_push_notification",
		Actor:  id.User,
		IP:     b.clientIP(r),
		Detail: title,
	})
	b.notificationsChanged()
	writeJSON(w, http.StatusCreated, created)
}

func (b *broker) adminDeleteNotification(w http.ResponseWriter, r *http.Request, id identity) {
	nid := r.PathValue("id")
	if !notificationIDRule.MatchString(nid) {
		accountError(w, 400, "通知编号无效")
		return
	}
	deleted, err := b.config.Accounts.deleteNotification(nid)
	if err != nil {
		accountError(w, 503, "删除通知失败")
		return
	}
	if !deleted {
		accountError(w, 404, "通知不存在")
		return
	}
	b.config.Accounts.audit(AuditEvent{
		Type:   "admin_delete_notification",
		Actor:  id.User,
		IP:     b.clientIP(r),
		Detail: nid,
	})
	b.notificationsChanged()
	w.WriteHeader(http.StatusNoContent)
}

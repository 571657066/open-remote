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
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"
)

func (b *broker) sendResetCode(w http.ResponseWriter, r *http.Request) {
	if b.config.Accounts == nil {
		accountError(w, 404, "服务器未启用账号功能")
		return
	}
	mailer, ok := b.config.Mailer.(passwordResetMailer)
	if !ok {
		accountError(w, 503, "服务器未配置密码重置邮件")
		return
	}
	if !b.admit("email_code", b.requestIP(r)) {
		accountError(w, 429, "请求过多，请稍后再试")
		return
	}
	var input struct {
		Email       string `json:"email"`
		CaptchaID   string `json:"captchaId"`
		CaptchaCode string `json:"captchaCode"`
	}
	if !decodeAccountJSON(w, r, &input) {
		return
	}
	email := canonicalUser(input.Email)
	if !validEmail(email) {
		accountError(w, 400, "请输入有效的邮箱地址")
		return
	}
	now := time.Now()
	if !b.captchas.verify(input.CaptchaID, input.CaptchaCode, now) {
		accountError(w, 400, "图形验证码错误或已过期")
		return
	}
	select {
	case b.resetMailSlots <- struct{}{}:
	default:
		accountError(w, 503, "邮件服务繁忙，请稍后再试")
		return
	}
	code, err := b.resetCodes.beginSend(email, now)
	if err != nil {
		<-b.resetMailSlots
		if errors.Is(err, errEmailCodeRate) {
			accountError(w, 429, err.Error())
		} else {
			accountError(w, 503, "邮件服务繁忙，请稍后再试")
		}
		return
	}
	// Return the same response without waiting for SMTP or revealing whether
	// the mailbox is registered. Only existing accounts can receive a code.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), 15*time.Second)
	go func() {
		defer cancel()
		defer func() { <-b.resetMailSlots }()
		exists, err := b.config.Accounts.exists(email)
		if err == nil && exists {
			err = mailer.SendPasswordResetCode(ctx, email, code, emailCodeTTL)
		}
		if err != nil {
			log.Print("password reset email could not be sent")
		}
		if err != nil || !exists {
			code = ""
		}
		_, _ = b.resetCodes.finishSend(email, code, now, true)
	}()
	writeJSON(w, http.StatusOK, map[string]any{
		"expires":  now.Add(emailCodeTTL).Unix(),
		"cooldown": int(emailCodeCooldown / time.Second),
	})
}

func (b *broker) resetAccountPassword(w http.ResponseWriter, r *http.Request) {
	if b.config.Accounts == nil {
		accountError(w, 404, "服务器未启用账号功能")
		return
	}
	if !b.admit("credentials", b.requestIP(r)) {
		accountError(w, 429, "尝试次数过多，请稍后再试")
		return
	}
	var input struct {
		Email    string `json:"email"`
		Code     string `json:"code"`
		Password string `json:"password"`
	}
	if !decodeAccountJSON(w, r, &input) {
		return
	}
	email := canonicalUser(input.Email)
	if !validEmail(email) {
		accountError(w, 400, "请输入有效的邮箱地址")
		return
	}
	if !emailCodeRule.MatchString(strings.TrimSpace(input.Code)) {
		accountError(w, 400, "请输入 6 位邮箱验证码")
		return
	}
	if n := utf8.RuneCountInString(input.Password); n < MinPasswordLength || n > MaxPasswordLength {
		accountError(w, 400, fmt.Sprintf("密码需为 %d–%d 位", MinPasswordLength, MaxPasswordLength))
		return
	}
	select {
	case b.passwordChecks <- struct{}{}:
		defer func() { <-b.passwordChecks }()
	default:
		accountError(w, 429, "账号服务正忙，请稍后再试")
		return
	}
	if !b.resetCodes.verifyAndConsume(email, input.Code, time.Now()) {
		accountError(w, 400, "邮箱验证码错误或已过期")
		return
	}
	if err := b.config.Accounts.resetPassword(email, input.Password); err != nil {
		accountError(w, 503, "密码重置失败，请重新获取验证码")
		return
	}
	b.config.Accounts.audit(AuditEvent{Type: "password_reset", User: email, IP: b.clientIP(r)})
	b.endOtherSessions(email, "")
	w.WriteHeader(http.StatusNoContent)
}

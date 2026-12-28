// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OpenRemote contributors. No warranty.

class FnosGatewayStatus {
  const FnosGatewayStatus({this.loggedIn = false, this.username = '', this.server = '', this.origin = ''});
  final bool loggedIn;
  final String username;
  final String server;
  final String origin;
}

class FnosGatewayLoginResult {
  const FnosGatewayLoginResult(this.ok, [this.error = '']);
  final bool ok;
  final String error;
}

Future<FnosGatewayStatus> readFnosGatewayStatus() async => const FnosGatewayStatus();

Future<FnosGatewayLoginResult> loginFnosGateway({
  required String server,
  required String username,
  required String password,
  String otp = '',
}) async =>
    const FnosGatewayLoginResult(false, '当前平台不支持本地飞牛登录');

Future<bool> refreshFnosGatewaySilently(Uri uri) async => false;

Future<bool> clearFnosGateway() async => false;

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

// Minimal self-contained JSON, Base64 and hostio frame helpers for the Linux worker.
#pragma once

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <unistd.h>
#include <variant>
#include <vector>

namespace openremote_linux {

// Mirrors internal/hostio/protocol.go.
constexpr uint8_t kFrameVideo = 1;
constexpr uint8_t kFrameAudio = 2;
constexpr uint8_t kFrameCommand = 3;
constexpr uint8_t kFrameClipboard = 4;
constexpr uint8_t kFrameVideoAV1 = 5;
constexpr uint8_t kFrameClipboardRich = 6;
constexpr uint8_t kFrameVideoColor = 7;

struct JsonValue;
using JsonObject = std::map<std::string, JsonValue>;
using JsonArray = std::vector<JsonValue>;

struct JsonValue {
  std::variant<std::nullptr_t, bool, double, std::string, JsonArray, JsonObject> data;

  JsonValue() : data(nullptr) {}
  JsonValue(std::nullptr_t) : data(nullptr) {}
  JsonValue(bool v) : data(v) {}
  JsonValue(int v) : data(static_cast<double>(v)) {}
  JsonValue(int64_t v) : data(static_cast<double>(v)) {}
  JsonValue(uint32_t v) : data(static_cast<double>(v)) {}
  JsonValue(double v) : data(v) {}
  JsonValue(const char* v) : data(std::string(v ? v : "")) {}
  JsonValue(std::string v) : data(std::move(v)) {}
  JsonValue(JsonArray v) : data(std::move(v)) {}
  JsonValue(JsonObject v) : data(std::move(v)) {}

  bool IsNull() const { return std::holds_alternative<std::nullptr_t>(data); }
  bool IsBool() const { return std::holds_alternative<bool>(data); }
  bool IsNumber() const { return std::holds_alternative<double>(data); }
  bool IsString() const { return std::holds_alternative<std::string>(data); }
  bool IsArray() const { return std::holds_alternative<JsonArray>(data); }
  bool IsObject() const { return std::holds_alternative<JsonObject>(data); }

  bool AsBool(bool fallback = false) const {
    return IsBool() ? std::get<bool>(data) : fallback;
  }
  double AsNumber(double fallback = 0.0) const {
    return IsNumber() ? std::get<double>(data) : fallback;
  }
  int AsInt(int fallback = 0) const {
    return IsNumber() ? static_cast<int>(std::llround(std::get<double>(data))) : fallback;
  }
  const std::string& AsString() const {
    static const std::string kEmpty;
    return IsString() ? std::get<std::string>(data) : kEmpty;
  }
  const JsonObject* AsObject() const {
    return IsObject() ? &std::get<JsonObject>(data) : nullptr;
  }
  const JsonArray* AsArray() const {
    return IsArray() ? &std::get<JsonArray>(data) : nullptr;
  }
};

namespace json {

inline std::string Str(const JsonObject& obj, const std::string& key, const std::string& fallback = {}) {
  const auto it = obj.find(key);
  return (it != obj.end() && it->second.IsString()) ? it->second.AsString() : fallback;
}

inline bool Flag(const JsonObject& obj, const std::string& key, bool fallback = false) {
  const auto it = obj.find(key);
  return (it != obj.end() && it->second.IsBool()) ? it->second.AsBool(fallback) : fallback;
}

inline double Num(const JsonObject& obj, const std::string& key, double fallback = 0.0) {
  const auto it = obj.find(key);
  return (it != obj.end() && it->second.IsNumber()) ? it->second.AsNumber(fallback) : fallback;
}

inline int Int(const JsonObject& obj, const std::string& key, int fallback = 0) {
  const auto it = obj.find(key);
  return (it != obj.end() && it->second.IsNumber()) ? it->second.AsInt(fallback) : fallback;
}

inline const JsonObject* Map(const JsonObject& obj, const std::string& key) {
  const auto it = obj.find(key);
  return it != obj.end() ? it->second.AsObject() : nullptr;
}

namespace detail {

inline void AppendEscaped(std::string& out, std::string_view s) {
  out.push_back('"');
  for (unsigned char c : s) {
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\b': out += "\\b"; break;
      case '\f': out += "\\f"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
  out.push_back('"');
}

inline void WriteValue(std::string& out, const JsonValue& v) {
  if (v.IsNull()) {
    out += "null";
  } else if (v.IsBool()) {
    out += v.AsBool() ? "true" : "false";
  } else if (v.IsNumber()) {
    const double n = v.AsNumber();
    if (!std::isfinite(n)) {
      out += "0";
    } else if (std::floor(n) == n && std::fabs(n) < 9e15) {
      out += std::to_string(static_cast<long long>(n));
    } else {
      char buf[64];
      std::snprintf(buf, sizeof(buf), "%.6g", n);
      out += buf;
    }
  } else if (v.IsString()) {
    AppendEscaped(out, v.AsString());
  } else if (const auto* arr = v.AsArray()) {
    out.push_back('[');
    for (size_t i = 0; i < arr->size(); ++i) {
      if (i > 0) out.push_back(',');
      WriteValue(out, (*arr)[i]);
    }
    out.push_back(']');
  } else if (const auto* obj = v.AsObject()) {
    out.push_back('{');
    bool first = true;
    for (const auto& [k, val] : *obj) {
      if (!first) out.push_back(',');
      first = false;
      AppendEscaped(out, k);
      out.push_back(':');
      WriteValue(out, val);
    }
    out.push_back('}');
  }
}

class Parser {
 public:
  explicit Parser(std::string_view input) : s_(input) {}

  std::optional<JsonValue> Parse() {
    SkipWs();
    auto v = ParseValue(0);
    if (!v) return std::nullopt;
    SkipWs();
    if (pos_ != s_.size()) return std::nullopt;
    return v;
  }

 private:
  void SkipWs() {
    while (pos_ < s_.size() && (s_[pos_] == ' ' || s_[pos_] == '\t' || s_[pos_] == '\r' || s_[pos_] == '\n')) {
      ++pos_;
    }
  }

  static void AppendUtf8(std::string& out, uint32_t cp) {
    if (cp <= 0x7f) {
      out.push_back(static_cast<char>(cp));
    } else if (cp <= 0x7ff) {
      out.push_back(static_cast<char>(0xc0 | (cp >> 6)));
      out.push_back(static_cast<char>(0x80 | (cp & 0x3f)));
    } else if (cp <= 0xffff) {
      out.push_back(static_cast<char>(0xe0 | (cp >> 12)));
      out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3f)));
      out.push_back(static_cast<char>(0x80 | (cp & 0x3f)));
    } else if (cp <= 0x10ffff) {
      out.push_back(static_cast<char>(0xf0 | (cp >> 18)));
      out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3f)));
      out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3f)));
      out.push_back(static_cast<char>(0x80 | (cp & 0x3f)));
    }
  }

  std::optional<uint16_t> ParseHex4() {
    if (pos_ + 4 > s_.size()) return std::nullopt;
    uint16_t val = 0;
    for (int i = 0; i < 4; ++i) {
      const char c = s_[pos_++];
      val <<= 4;
      if (c >= '0' && c <= '9') val |= static_cast<uint16_t>(c - '0');
      else if (c >= 'a' && c <= 'f') val |= static_cast<uint16_t>(c - 'a' + 10);
      else if (c >= 'A' && c <= 'F') val |= static_cast<uint16_t>(c - 'A' + 10);
      else return std::nullopt;
    }
    return val;
  }

  std::optional<std::string> ParseString() {
    if (pos_ >= s_.size() || s_[pos_] != '"') return std::nullopt;
    ++pos_;
    std::string out;
    while (pos_ < s_.size()) {
      const char c = s_[pos_++];
      if (c == '"') return out;
      if (static_cast<unsigned char>(c) < 0x20) return std::nullopt;
      if (c != '\\') {
        out.push_back(c);
        continue;
      }
      if (pos_ >= s_.size()) return std::nullopt;
      const char esc = s_[pos_++];
      switch (esc) {
        case '"': out.push_back('"'); break;
        case '\\': out.push_back('\\'); break;
        case '/': out.push_back('/'); break;
        case 'b': out.push_back('\b'); break;
        case 'f': out.push_back('\f'); break;
        case 'n': out.push_back('\n'); break;
        case 'r': out.push_back('\r'); break;
        case 't': out.push_back('\t'); break;
        case 'u': {
          auto hi = ParseHex4();
          if (!hi) return std::nullopt;
          uint32_t cp = *hi;
          if (cp >= 0xd800 && cp <= 0xdbff) {
            if (pos_ + 2 <= s_.size() && s_[pos_] == '\\' && s_[pos_ + 1] == 'u') {
              pos_ += 2;
              auto lo = ParseHex4();
              if (!lo || *lo < 0xdc00 || *lo > 0xdfff) return std::nullopt;
              cp = 0x10000 + (((cp - 0xd800) << 10) | (*lo - 0xdc00));
            } else {
              return std::nullopt;
            }
          }
          AppendUtf8(out, cp);
          break;
        }
        default: return std::nullopt;
      }
    }
    return std::nullopt;
  }

  std::optional<JsonValue> ParseValue(int depth) {
    if (depth > 32 || pos_ >= s_.size()) return std::nullopt;
    const char c = s_[pos_];
    if (c == '"') {
      auto s = ParseString();
      return s ? std::optional<JsonValue>(std::move(*s)) : std::nullopt;
    }
    if (c == '{') {
      ++pos_;
      JsonObject obj;
      SkipWs();
      if (pos_ < s_.size() && s_[pos_] == '}') {
        ++pos_;
        return JsonValue(std::move(obj));
      }
      while (true) {
        SkipWs();
        auto key = ParseString();
        if (!key) return std::nullopt;
        SkipWs();
        if (pos_ >= s_.size() || s_[pos_] != ':') return std::nullopt;
        ++pos_;
        SkipWs();
        auto val = ParseValue(depth + 1);
        if (!val) return std::nullopt;
        obj[std::move(*key)] = std::move(*val);
        SkipWs();
        if (pos_ >= s_.size()) return std::nullopt;
        if (s_[pos_] == '}') {
          ++pos_;
          return JsonValue(std::move(obj));
        }
        if (s_[pos_] != ',') return std::nullopt;
        ++pos_;
      }
    }
    if (c == '[') {
      ++pos_;
      JsonArray arr;
      SkipWs();
      if (pos_ < s_.size() && s_[pos_] == ']') {
        ++pos_;
        return JsonValue(std::move(arr));
      }
      while (true) {
        SkipWs();
        auto val = ParseValue(depth + 1);
        if (!val) return std::nullopt;
        arr.push_back(std::move(*val));
        SkipWs();
        if (pos_ >= s_.size()) return std::nullopt;
        if (s_[pos_] == ']') {
          ++pos_;
          return JsonValue(std::move(arr));
        }
        if (s_[pos_] != ',') return std::nullopt;
        ++pos_;
      }
    }
    if (s_.substr(pos_, 4) == "true") {
      pos_ += 4;
      return JsonValue(true);
    }
    if (s_.substr(pos_, 5) == "false") {
      pos_ += 5;
      return JsonValue(false);
    }
    if (s_.substr(pos_, 4) == "null") {
      pos_ += 4;
      return JsonValue(nullptr);
    }
    if (c == '-' || (c >= '0' && c <= '9')) {
      const size_t start = pos_;
      if (s_[pos_] == '-') ++pos_;
      while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') ++pos_;
      if (pos_ < s_.size() && s_[pos_] == '.') {
        ++pos_;
        while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') ++pos_;
      }
      if (pos_ < s_.size() && (s_[pos_] == 'e' || s_[pos_] == 'E')) {
        ++pos_;
        if (pos_ < s_.size() && (s_[pos_] == '+' || s_[pos_] == '-')) ++pos_;
        while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') ++pos_;
      }
      std::string token(s_.substr(start, pos_ - start));
      char* end = nullptr;
      const double n = std::strtod(token.c_str(), &end);
      if (!end || *end != '\0' || !std::isfinite(n)) return std::nullopt;
      return JsonValue(n);
    }
    return std::nullopt;
  }

  std::string_view s_;
  size_t pos_ = 0;
};

}  // namespace detail

inline std::string Stringify(const JsonValue& v) {
  std::string out;
  detail::WriteValue(out, v);
  return out;
}

inline std::optional<JsonValue> Parse(std::string_view input) {
  return detail::Parser(input).Parse();
}

}  // namespace json

inline std::string Base64Encode(const uint8_t* data, size_t len) {
  static constexpr char kTable[] =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  std::string out;
  out.reserve(((len + 2) / 3) * 4);
  for (size_t i = 0; i < len; i += 3) {
    const uint32_t b0 = data[i];
    const uint32_t b1 = (i + 1 < len) ? data[i + 1] : 0;
    const uint32_t b2 = (i + 2 < len) ? data[i + 2] : 0;
    const uint32_t triple = (b0 << 16) | (b1 << 8) | b2;
    out.push_back(kTable[(triple >> 18) & 0x3f]);
    out.push_back(kTable[(triple >> 12) & 0x3f]);
    out.push_back((i + 1 < len) ? kTable[(triple >> 6) & 0x3f] : '=');
    out.push_back((i + 2 < len) ? kTable[triple & 0x3f] : '=');
  }
  return out;
}

inline std::optional<std::vector<uint8_t>> Base64Decode(std::string_view input) {
  auto decode_char = [](unsigned char c) -> int {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
  };
  std::vector<uint8_t> out;
  out.reserve((input.size() / 4) * 3);
  int vals[4];
  int count = 0;
  int pad = 0;
  for (unsigned char c : input) {
    if (c == '\r' || c == '\n' || c == ' ' || c == '\t') continue;
    if (c == '=') {
      if (count < 2) return std::nullopt;
      vals[count++] = 0;
      ++pad;
    } else {
      if (pad > 0) return std::nullopt;
      const int v = decode_char(c);
      if (v < 0) return std::nullopt;
      vals[count++] = v;
    }
    if (count == 4) {
      const uint32_t triple = (static_cast<uint32_t>(vals[0]) << 18) |
                              (static_cast<uint32_t>(vals[1]) << 12) |
                              (static_cast<uint32_t>(vals[2]) << 6) |
                              static_cast<uint32_t>(vals[3]);
      out.push_back(static_cast<uint8_t>((triple >> 16) & 0xff));
      if (pad < 2) out.push_back(static_cast<uint8_t>((triple >> 8) & 0xff));
      if (pad < 1) out.push_back(static_cast<uint8_t>(triple & 0xff));
      count = 0;
      pad = 0;
    }
  }
  if (count != 0) return std::nullopt;
  return out;
}

// Thread-safe hostio binary frame writer to stdout (fd 1).
class FrameWriter {
 public:
  explicit FrameWriter(int fd = STDOUT_FILENO) : fd_(fd) {}

  bool WriteFrame(uint8_t kind, const uint8_t* data, size_t size) {
    if (size == 0 || size > (16u << 20)) return false;
    uint8_t header[5];
    header[0] = kind;
    header[1] = static_cast<uint8_t>((size >> 24) & 0xff);
    header[2] = static_cast<uint8_t>((size >> 16) & 0xff);
    header[3] = static_cast<uint8_t>((size >> 8) & 0xff);
    header[4] = static_cast<uint8_t>(size & 0xff);
    std::lock_guard<std::mutex> lock(mu_);
    if (closed_) return false;
    return WriteAll(header, sizeof(header)) && WriteAll(data, size);
  }

  bool WriteJson(const JsonObject& obj, uint8_t kind = kFrameCommand) {
    const std::string body = json::Stringify(JsonValue(obj));
    return WriteFrame(kind, reinterpret_cast<const uint8_t*>(body.data()), body.size());
  }

  void Close() {
    std::lock_guard<std::mutex> lock(mu_);
    closed_ = true;
  }

 private:
  bool WriteAll(const uint8_t* ptr, size_t remaining) {
    while (remaining > 0) {
      const ssize_t n = ::write(fd_, ptr, remaining);
      if (n <= 0) {
        closed_ = true;
        return false;
      }
      ptr += n;
      remaining -= static_cast<size_t>(n);
    }
    return true;
  }

  int fd_;
  std::mutex mu_;
  bool closed_ = false;
};

}  // namespace openremote_linux

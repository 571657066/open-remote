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

// Minimal JSON <-> flutter::EncodableValue, for the open-remote helper's
// messages (small objects of strings, numbers, booleans, lists and maps).
#ifndef OPENREMOTE_NATIVE_REMOTE_JSON_H_
#define OPENREMOTE_NATIVE_REMOTE_JSON_H_

#include <flutter/encodable_value.h>

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <optional>
#include <string>
#include <string_view>

namespace openremote_native {
namespace json {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace detail {

class Parser {
 public:
  explicit Parser(std::string_view text) : s_(text) {}

  std::optional<EncodableValue> Parse() {
    auto value = Value(0);
    Space();
    if (!value || i_ != s_.size()) return std::nullopt;
    return value;
  }

 private:
  std::string_view s_;
  size_t i_ = 0;

  void Space() {
    while (i_ < s_.size() && (s_[i_] == ' ' || s_[i_] == '\t' || s_[i_] == '\n' || s_[i_] == '\r')) ++i_;
  }

  bool Literal(std::string_view word) {
    if (s_.substr(i_, word.size()) != word) return false;
    i_ += word.size();
    return true;
  }

  std::optional<EncodableValue> Value(int depth) {
    if (depth > 32) return std::nullopt;
    Space();
    if (i_ >= s_.size()) return std::nullopt;
    const char c = s_[i_];
    if (c == '{') return Object(depth);
    if (c == '[') return Array(depth);
    if (c == '"') {
      auto text = String();
      if (!text) return std::nullopt;
      return EncodableValue(*text);
    }
    if (Literal("true")) return EncodableValue(true);
    if (Literal("false")) return EncodableValue(false);
    if (Literal("null")) return EncodableValue();
    return Number();
  }

  std::optional<EncodableValue> Object(int depth) {
    ++i_;
    EncodableMap map;
    Space();
    if (i_ < s_.size() && s_[i_] == '}') {
      ++i_;
      return EncodableValue(map);
    }
    while (true) {
      Space();
      if (i_ >= s_.size() || s_[i_] != '"') return std::nullopt;
      auto key = String();
      if (!key) return std::nullopt;
      Space();
      if (i_ >= s_.size() || s_[i_] != ':') return std::nullopt;
      ++i_;
      auto value = Value(depth + 1);
      if (!value) return std::nullopt;
      map[EncodableValue(*key)] = std::move(*value);
      Space();
      if (i_ >= s_.size()) return std::nullopt;
      if (s_[i_] == ',') {
        ++i_;
        continue;
      }
      if (s_[i_] == '}') {
        ++i_;
        return EncodableValue(map);
      }
      return std::nullopt;
    }
  }

  std::optional<EncodableValue> Array(int depth) {
    ++i_;
    EncodableList list;
    Space();
    if (i_ < s_.size() && s_[i_] == ']') {
      ++i_;
      return EncodableValue(list);
    }
    while (true) {
      auto value = Value(depth + 1);
      if (!value) return std::nullopt;
      list.push_back(std::move(*value));
      Space();
      if (i_ >= s_.size()) return std::nullopt;
      if (s_[i_] == ',') {
        ++i_;
        continue;
      }
      if (s_[i_] == ']') {
        ++i_;
        return EncodableValue(list);
      }
      return std::nullopt;
    }
  }

  static void Utf8(std::string& out, uint32_t cp) {
    if (cp < 0x80) {
      out += static_cast<char>(cp);
    } else if (cp < 0x800) {
      out += static_cast<char>(0xC0 | (cp >> 6));
      out += static_cast<char>(0x80 | (cp & 0x3F));
    } else if (cp < 0x10000) {
      out += static_cast<char>(0xE0 | (cp >> 12));
      out += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
      out += static_cast<char>(0x80 | (cp & 0x3F));
    } else {
      out += static_cast<char>(0xF0 | (cp >> 18));
      out += static_cast<char>(0x80 | ((cp >> 12) & 0x3F));
      out += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
      out += static_cast<char>(0x80 | (cp & 0x3F));
    }
  }

  bool Hex4(uint32_t* out) {
    if (i_ + 4 > s_.size()) return false;
    uint32_t v = 0;
    for (int k = 0; k < 4; ++k) {
      const char h = s_[i_++];
      v <<= 4;
      if (h >= '0' && h <= '9') v |= h - '0';
      else if (h >= 'a' && h <= 'f') v |= h - 'a' + 10;
      else if (h >= 'A' && h <= 'F') v |= h - 'A' + 10;
      else return false;
    }
    *out = v;
    return true;
  }

  std::optional<std::string> String() {
    ++i_;
    std::string out;
    while (i_ < s_.size()) {
      const char c = s_[i_++];
      if (c == '"') return out;
      if (c != '\\') {
        out += c;
        continue;
      }
      if (i_ >= s_.size()) return std::nullopt;
      const char e = s_[i_++];
      switch (e) {
        case '"': out += '"'; break;
        case '\\': out += '\\'; break;
        case '/': out += '/'; break;
        case 'b': out += '\b'; break;
        case 'f': out += '\f'; break;
        case 'n': out += '\n'; break;
        case 'r': out += '\r'; break;
        case 't': out += '\t'; break;
        case 'u': {
          uint32_t cp = 0;
          if (!Hex4(&cp)) return std::nullopt;
          if (cp >= 0xD800 && cp < 0xDC00 && i_ + 6 <= s_.size() && s_[i_] == '\\' && s_[i_ + 1] == 'u') {
            i_ += 2;
            uint32_t low = 0;
            if (!Hex4(&low)) return std::nullopt;
            if (low >= 0xDC00 && low < 0xE000) cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
          }
          Utf8(out, cp);
          break;
        }
        default:
          return std::nullopt;
      }
    }
    return std::nullopt;
  }

  std::optional<EncodableValue> Number() {
    const size_t start = i_;
    bool real = false;
    if (i_ < s_.size() && s_[i_] == '-') ++i_;
    while (i_ < s_.size()) {
      const char c = s_[i_];
      if (c >= '0' && c <= '9') {
        ++i_;
      } else if (c == '.' || c == 'e' || c == 'E' || c == '+' || c == '-') {
        real = true;
        ++i_;
      } else {
        break;
      }
    }
    if (i_ == start) return std::nullopt;
    const std::string text(s_.substr(start, i_ - start));
    if (!real) {
      const long long v = std::strtoll(text.c_str(), nullptr, 10);
      if (v >= INT32_MIN && v <= INT32_MAX) return EncodableValue(static_cast<int32_t>(v));
      return EncodableValue(static_cast<int64_t>(v));
    }
    return EncodableValue(std::strtod(text.c_str(), nullptr));
  }
};

inline void Quote(std::string& out, const std::string& text) {
  out += '"';
  for (const unsigned char c : text) {
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out += static_cast<char>(c);
        }
    }
  }
  out += '"';
}

inline void Write(std::string& out, const EncodableValue& value) {
  if (const auto* b = std::get_if<bool>(&value)) {
    out += *b ? "true" : "false";
  } else if (const auto* i = std::get_if<int32_t>(&value)) {
    out += std::to_string(*i);
  } else if (const auto* l = std::get_if<int64_t>(&value)) {
    out += std::to_string(*l);
  } else if (const auto* d = std::get_if<double>(&value)) {
    if (!std::isfinite(*d)) {
      out += "null";
    } else {
      char buf[32];
      std::snprintf(buf, sizeof(buf), "%.17g", *d);
      out += buf;
    }
  } else if (const auto* s = std::get_if<std::string>(&value)) {
    Quote(out, *s);
  } else if (const auto* list = std::get_if<EncodableList>(&value)) {
    out += '[';
    bool first = true;
    for (const auto& item : *list) {
      if (!first) out += ',';
      first = false;
      Write(out, item);
    }
    out += ']';
  } else if (const auto* map = std::get_if<EncodableMap>(&value)) {
    out += '{';
    bool first = true;
    for (const auto& [key, item] : *map) {
      const auto* name = std::get_if<std::string>(&key);
      if (!name) continue;
      if (!first) out += ',';
      first = false;
      Quote(out, *name);
      out += ':';
      Write(out, item);
    }
    out += '}';
  } else {
    out += "null";
  }
}

}  // namespace detail

inline std::optional<EncodableValue> Parse(std::string_view text) { return detail::Parser(text).Parse(); }

inline std::string Stringify(const EncodableValue& value) {
  std::string out;
  detail::Write(out, value);
  return out;
}

// Field helpers for maps.
inline const EncodableValue* Field(const EncodableMap& map, const char* key) {
  auto it = map.find(EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

inline std::string Str(const EncodableMap& map, const char* key, const std::string& fallback = "") {
  const auto* v = Field(map, key);
  if (!v) return fallback;
  if (const auto* s = std::get_if<std::string>(v)) return *s;
  return fallback;
}

inline double Num(const EncodableMap& map, const char* key, double fallback = 0) {
  const auto* v = Field(map, key);
  if (!v) return fallback;
  if (const auto* i = std::get_if<int32_t>(v)) return *i;
  if (const auto* l = std::get_if<int64_t>(v)) return static_cast<double>(*l);
  if (const auto* d = std::get_if<double>(v)) return *d;
  return fallback;
}

inline bool Has(const EncodableMap& map, const char* key) {
  const auto* v = Field(map, key);
  return v && (std::holds_alternative<int32_t>(*v) || std::holds_alternative<int64_t>(*v) ||
               std::holds_alternative<double>(*v));
}

inline bool Bool(const EncodableMap& map, const char* key) {
  const auto* v = Field(map, key);
  if (!v) return false;
  if (const auto* b = std::get_if<bool>(v)) return *b;
  return false;
}

inline const EncodableMap* Map(const EncodableMap& map, const char* key) {
  const auto* v = Field(map, key);
  return v ? std::get_if<EncodableMap>(v) : nullptr;
}

}  // namespace json
}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_REMOTE_JSON_H_

#pragma once

// TC002 side of the private assistant link. No HTTP server, Slack credentials
// or general command dispatcher. Times come from the runtime's monotonic clock.
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/hmac.h>
#include <openssl/rand.h>
#include <algorithm>
#include <array>
#include <cstdint>
#include <deque>
#include <memory>
#include <string>

namespace smokeos {
using Bytes = std::string;

inline Bytes number(uint32_t n) {
  Bytes b(4, 0);
  for (int i = 3; i >= 0; --i) { b[i] = static_cast<char>(n); n >>= 8; }
  return b;
}

inline uint32_t value(const Bytes& b, size_t pos) {
  uint32_t n = 0;
  for (int i = 0; i < 4; ++i) n = (n << 8) | static_cast<unsigned char>(b.at(pos+i));
  return n;
}

inline Bytes hex(const Bytes& b) {
  constexpr char digits[] = "0123456789abcdef";
  Bytes out;
  for (unsigned char c : b) { out += digits[c>>4]; out += digits[c&15]; }
  return out;
}

inline Bytes randomBytes(int size) {
  Bytes out(size, 0);
  if (RAND_bytes(reinterpret_cast<unsigned char*>(out.data()), size) != 1) return {};
  return out;
}

// Each role has an independent high-entropy USB-provisioned secret. Derive
// fresh keys from BOTH nonces. Direction and counter make each GCM IV unique.
struct Session {
  std::array<unsigned char, 32> key{};
  uint32_t sent = 0, received = 0;
  bool valid = false;
  ~Session() { OPENSSL_cleanse(key.data(), key.size()); }

  bool derive(const Bytes& secret, const Bytes& hello, const Bytes& challenge) {
    Bytes input = "smokeOS/1" + hello + challenge;
    unsigned int size = 0;
    sent = received = 0;
    return valid = secret.size() == 32 && hello.size() == 18 && challenge.size() == 18 &&
        HMAC(EVP_sha256(), secret.data(), 32, reinterpret_cast<const unsigned char*>(input.data()),
             input.size(), key.data(), &size) && size == key.size();
  }

  Bytes crypt(bool encrypt, const Bytes& input, uint32_t counter) const {
    if (!valid || counter == 0 || input.empty() || input.size() > 200 ||
        (!encrypt && input.size() <= 16)) return {};
    const Bytes iv = Bytes(encrypt ? "fromTC02" : "toTC002!") + number(counter);
    using Context = std::unique_ptr<EVP_CIPHER_CTX, decltype(&EVP_CIPHER_CTX_free)>;
    Context ctx(EVP_CIPHER_CTX_new(), EVP_CIPHER_CTX_free);
    const int size = static_cast<int>(input.size()) - (encrypt ? 0 : 16);
    Bytes out(size+16, 0);
    auto* dst = reinterpret_cast<unsigned char*>(out.data());
    int n = 0, tail = 0;
    if (!ctx || !EVP_CipherInit_ex(ctx.get(), EVP_aes_256_gcm(), nullptr, key.data(),
                                  reinterpret_cast<const unsigned char*>(iv.data()), encrypt) ||
        !EVP_CipherUpdate(ctx.get(), dst, &n, reinterpret_cast<const unsigned char*>(input.data()), size) ||
        (!encrypt && !EVP_CIPHER_CTX_ctrl(ctx.get(), EVP_CTRL_GCM_SET_TAG, 16,
                                          const_cast<char*>(input.data()+size))) ||
        EVP_CipherFinal_ex(ctx.get(), dst+n, &tail) != 1 || n+tail != size ||
        (encrypt && !EVP_CIPHER_CTX_ctrl(ctx.get(), EVP_CTRL_GCM_GET_TAG, 16, dst+size))) return {};
    out.resize(size+(encrypt ? 16 : 0));
    return out;
  }

  Bytes seal(char role, const Bytes& body) {
    if (sent == UINT32_MAX) return {};
    auto data = crypt(true, body, ++sent);
    return data.empty() ? Bytes() : role + number(sent) + data;
  }

  Bytes open(const Bytes& wire) {
    if (wire.size() < 22 || wire.size() > 182) return {};
    auto n = value(wire, 1);
    if (n <= received) return {};
    auto body = crypt(false, wire.substr(5), n);
    if (!body.empty()) received = n;
    return body;
  }
};

class Link {
  struct Peer {
    Session current, candidate;
    int64_t last = -1, started = -1;
    bool live = false;
  };
  Peer mac, pc;
  char owner = 0;
  bool live;
  int64_t windowsAt = -1, expires = 0, retry = 0;
  Bytes audio, id, root, answer;
  size_t offset = 0, end = 0;
  int attempts = 0;
  bool reserved = false;
  std::deque<Bytes> outgoing, events, seen;

  Peer& peer(char role) { return role == 'M' ? mac : pc; }
  void send(char role, const Bytes& body) {
    if (!role || outgoing.size() >= 48) return;
    auto wire = peer(role).current.seal(role, body);
    if (!wire.empty()) outgoing.push_back(std::move(wire));
  }
  void emit(const Bytes& event) {
    if (events.size() < 32) events.push_back(event);
  }
  void forgetAudio() {
    if (!audio.empty()) OPENSSL_cleanse(audio.data(), audio.size());
    audio.clear();
    offset = end = 0;
  }
  void select(int64_t now) {
    for (char role : {'M','W'}) {
      auto& p = peer(role);
      if (p.last >= 0 && now-p.last >= 8500) {
        p.last = -1;
        p.current = Session();
      }
      if (p.started >= 0 && now-p.started >= 5000) { p.started = -1; p.candidate = Session(); }
    }
    if (!id.empty() && now >= expires) finish("ECHECK HOST");
    if (owner && peer(owner).last >= 0) return;
    if (owner && !id.empty() && !reserved) finish("EASK AGAIN");
    owner = 0;
    answer.clear();
    if (mac.last >= 0) owner = 'M';
    else if (pc.last >= 0 && now >= windowsAt) owner = 'W';
    if (owner && reserved) send(owner, "Q"+id+root);
  }
  void window(int64_t now) {
    if (++attempts > 5) { finish("EASK AGAIN"); return; }
    end = std::min(audio.size(), offset+8*128);
    for (size_t pos = offset; pos < end; pos += 128) {
      send(owner, (pos+128 >= end ? "d" : "D")+id+number(pos)+number(audio.size())+audio.substr(pos,128));
    }
    retry = now+900;
  }
  void finish(const Bytes& event) {
    if (!event.empty()) emit(event);
    forgetAudio();
    id.clear();
    answer.clear();
    root.clear();
    reserved = false;
    attempts = 0;
  }
 public:
  explicit Link(bool useSlack): live(useSlack) {}
  ~Link() { forgetAudio(); }
  void cancel() { finish(""); }
  char ready(int64_t now) { select(now); return owner; }
  bool start(Bytes wav, int64_t now) {
    if (!ready(now) || !id.empty() || wav.size() < 46 || wav.size() > 641004) return false;
    id = hex(randomBytes(8));
    if (id.empty()) return false;
    expires = now + 240000;
    audio = std::move(wav);
    window(now);
    return true;
  }
  // Only hello processing requires access to a pairing file.
  void receive(const Bytes& wire, const Bytes& secret, int64_t now) {
    select(now);
    if (wire.empty()) return;
    const bool hello = wire.size() == 18 && wire[0] == '?';
    char role = wire[hello ? 1 : 0];
    if (role != 'M' && role != 'W') return;
    auto& p = peer(role);
    if (hello) {
      if (p.last >= 0 || (p.started >= 0 && now-p.started < 1000) || outgoing.size() >= 48) return;
      Bytes challenge = Bytes("!") + role + randomBytes(16);
      if (!p.candidate.derive(secret, wire, challenge)) return;
      p.started = now;
      outgoing.push_back(challenge);
      return;
    }
    Bytes msg = p.last < 0 ? p.candidate.open(wire) : p.current.open(wire);
    if (msg.empty()) return;
    if (msg == "P0" || msg == "P1") {
      if ((msg == "P1") != live) return;
      if (p.last < 0) {
        p.current = p.candidate;
        p.candidate = Session();
        p.started = -1;
        if (role == 'W') windowsAt = now+1300;
      }
      p.last = now;
      select(now);
      send(role, owner == role ? "Y" : "Z");
      return;
    }
    if (p.last < 0 || role != owner) return;
    p.last = now;
    if (msg == "C") { emit("C"); return; }
    if (msg[0] == 'N') {
      auto split = msg.find(' ',1);
      if (split == Bytes::npos || split < 2 || split > 32 || split+1 >= msg.size()) return;
      auto ts = msg.substr(1,split-1);
      if (std::find(seen.begin(),seen.end(),ts) == seen.end()) {
        seen.push_back(ts);
        if (seen.size() > 64) seen.pop_front();
        emit("N"+msg.substr(split+1));
      }
      return;
    }
    if (id.empty() || msg.size() < 17 || msg.compare(1,16,id) != 0) return;
    const char op = msg[0];
    if (op == 'E') { finish("ECHECK HOST"); return; }
    if (op == 'A' && msg.size() == 21 && !audio.empty()) {
      auto next = value(msg,17);
      if (next <= offset || next > end || (next < audio.size() && next%128)) return;
      offset = next;
      attempts = 0;
      if (offset == audio.size()) forgetAudio();
      else window(now);
    } else if (op == 'S' && !reserved && audio.empty() && live) {
      // The first eight hex characters form the exact DONE marker. Consume
      // the grant before queueing it. A lost grant can only lead to lookup.
      reserved = true;
      send(owner,"G"+id);
    } else if (op == 'R' && reserved && root.empty() && msg.size() <= 41 &&
               msg.find_first_not_of("0123456789.",17) == Bytes::npos) {
      root = msg.substr(17);
    } else if ((op == 'T' || op == 'F') && audio.empty() && (!live || reserved) && msg.size() >= 21) {
      if (value(msg,17) != answer.size() || answer.size()+msg.size()-21 > 2048) {
        finish("ECHECK HOST");
        return;
      }
      answer += msg.substr(21);
      if (op == 'F') finish(answer.empty() ? "ECHECK HOST" : "F"+answer);
    }
  }
  Bytes next(int64_t now) {
    select(now);
    if (!audio.empty() && now >= retry && outgoing.empty()) window(now);
    if (outgoing.empty()) return {};
    Bytes result = std::move(outgoing.front());
    outgoing.pop_front();
    return result;
  }
  Bytes event() {
    if (events.empty()) return {};
    Bytes result = std::move(events.front());
    events.pop_front();
    return result;
  }
};
}  // namespace smokeos

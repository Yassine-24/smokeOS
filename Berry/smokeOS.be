# @name    smokeOS
# @desc    Smoke assistant for the 52x16 clock. Speech and Slack stay on the computer.
# @version 1.4
# @author  smokeOS
# @needs   voice
# @display 52x16
# @config  radio bool "Bluetooth (smokeOS firmware only)" default=false
# @config  radio_live bool "Send Bluetooth dial questions to Smoke in Slack" default=false
# @config  speak bool "Speak dial replies" default=false
# @config  motion bool "Animate Smoke" default=true
# @config  chirp bool "Chirp on new updates" default=true
# @secret  clock label="smokeOS clock key" hosts=127.0.0.1

import json

class SmokeOS
  var mode, notice, unread, lines, reply_from
  var fetching, jump_from, base, headers, shown_seq
  var mic, turn, deadline, visible, pending, alphabet, failures
  var mac_url, pc_url, host, paired, good_at, home_live
  var radio, service, advert, link, uuid, wire
  var cloud, palette, motion, chirp, digits, word_new, page_ms

  def init()
    self.page_ms = 1500
    # 18x14 sprite from Resources/SmokeIcon. Keep the contour and palette off the frame loop.
    self.palette = {"F":0xD95E46, "O":0xFF9171, "B":0xF98463,
                    "W":0xEEF1FF, "H":0xFFFFFF, "S":0xBBC7E7}
    self.cloud = [
      "......BBBBBB......",
      "....BBWWWW..BB....",
      "...B.WWWWW.WW.B...",
      "..B..WWWWWWWWW.B..",
      ".B.WWWWWWWWWWW..B.",
      ".BBWHWWWWWWWWWWBB.",
      "FOOWWWWWWWWWWWWOOF",
      "FOOWWWWWWWWWWWWOOF",
      "FOOWWWWWWWWWWWWOOF",
      "FOOSWWWWWWWWWWWOOF",
      ".FFSWWWWWWWWWSSFF.",
      "...SWWWWWWWWWS....",
      "....SSS.WWWSS.....",
      "........SSSS......"
    ]
    # 5x7 digits and the word NEW. Each row is a bit mask, high bit on the left.
    self.digits = [
      [4, 12, 4, 4, 4, 4, 14],
      [14, 17, 1, 6, 8, 16, 31],
      [14, 17, 1, 6, 1, 17, 14],
      [17, 17, 17, 31, 1, 1, 1],
      [31, 16, 30, 1, 1, 17, 14],
      [14, 16, 16, 30, 17, 17, 14],
      [31, 1, 2, 4, 8, 8, 8],
      [14, 17, 17, 14, 17, 17, 14],
      [14, 17, 17, 15, 1, 1, 14]
    ]
    self.word_new = [0x117d1, 0x19411, 0x15411, 0x15795, 0x13415, 0x11415, 0x117ca]
    self.mode = "idle"
    self.notice = ""
    self.lines = [""]
    self.reply_from = 0
    self.fetching = false
    self.jump_from = 0
    self.unread = -1
    self.shown_seq = -1
    self.visible = false
    self.pending = ""
    self.turn = ""
    self.deadline = 0
    self.failures = 0
    # The upload helper sets the LAN host here and in @secret together.
    self.base = "http://127.0.0.1:8766/smokeos"
    self.mac_url = self.base
    self.pc_url = ""
    self.paired = self.pc_url != ""
    self.good_at = nil
    self.host = ""
    self.headers = {}
    self.mic = nil
    if self.paired || self.base != "http://127.0.0.1:8766/smokeos"
      self.headers["Authorization"] = "Bearer {secret:clock}"
      try
        import voice
        self.mic = voice
      except ..
      end
    end
    self.alphabet = {}
    var allowed = " ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.,:!?-/'+#"
    var lower = "abcdefghijklmnopqrstuvwxyz"
    for i: 0 .. size(allowed)-1 self.alphabet[allowed[i]] = allowed[i] end
    for i: 0 .. 25 self.alphabet[lower[i]] = allowed[i+1] end
  end

  def setup()
    self.motion = store.get("motion", true)
    self.chirp = store.get("chirp", true)
    self.radio = store.get("radio", false)
    if self.radio
      self.unread = 0
      try
        import voice
        import ble
        self.mic = voice
        self.link = ble
        self.uuid = "bfa00100-88e4-46cb-bac1-2e122a734bc9"
        self.wire = "bfa00101-88e4-46cb-bac1-2e122a734bc9"
        if self.mic.smoke("init", store.get("radio_live", false)) != "OK" return end
        self.start_radio()
        timer.every(100, / -> self.pump())
      except ..
        self.link = nil
      end
      return
    end
    if self.paired
      self.home_live = store.get("home_live", false)
      self.choose(self.mac_url == "" ? "pc" : "mac")
    end
    self.poll()
  end

  # A Wi-Fi turn stays with the same host from capture to reply. Never
  # repeat a POST if the host loses the connection before the receipt.
  def choose(host)
    self.host = host
    self.base = host == "pc" ? self.pc_url : self.mac_url
    self.headers = {"Authorization":host == "pc" ? "Bearer {secret:pc}" : "Bearer {secret:clock}",
                    "X-SmokeOS-Mode":self.home_live ? "live" : "demo"}
    self.good_at = nil
  end

  def unavailable()
    if self.deadline != 0
      self.failures += 1
      if self.failures >= 3 self.fail("CHECK HOST") end
      return
    end
    self.good_at = nil
    if self.mac_url != "" self.choose(self.host == "pc" ? "mac" : "pc") end
  end

  def start_radio()
    if self.link == nil return end
    if self.service == nil
      self.service = self.link.serve(self.uuid, [{"uuid":self.wire,"props":"wne"}],
                                     / info -> self.incoming(info))
    end
    if self.service != nil && self.advert == nil && self.link.state() == "on"
      self.advert = self.link.advertise({"uuids":[self.uuid],"name":"smokeOS"})
    end
  end

  def incoming(info)
    if info.contains("write") && info.contains("data")
      self.mic.smoke("packet", info["data"].tohex())
      self.pump()
    end
  end

  def pump()
    if self.service == nil return end
    # Drain one bounded window. The native extension owns the audio and keys.
    for i: 1 .. 10
      var data = self.mic.smoke("next", nil)
      if data == "" break end
      if !self.link.set(self.service, self.wire, data) break end
    end
    var event = self.mic.smoke("event", nil)
    if event == "" return end
    var kind = event[0]
    if kind == "C"
      self.unread = 0
      self.pending = ""
      self.jump_from = 0
    elif kind == "N"
      self.unread += 1
      self.pending = self.clean(event[1..])
      if self.pending == "" self.pending = self.unread_label(self.unread) end
      self.jump_from = self.visible && self.motion && self.mode == "idle" ? now_ms() : 0
    elif self.visible && self.mode == "thinking"
      self.deadline = 0
      if kind == "E" return self.fail(event[1..]) end
      if kind == "F"
        self.show_reply(event[1..], "reply")
        if store.get("speak", false) && sound.can("speech")
          sound.play({"speech":self.take(self.clean(event[1..]), 500)})
        end
      end
    end
  end

  def on_show()
    self.visible = true
    self.poll()
  end

  def on_hide()
    self.visible = false
    if self.mic != nil self.mic.cancel() end
    if self.link != nil self.mic.smoke("cancel", nil) end
    self.turn = ""
    self.deadline = 0
    self.mode = "idle"
    self.reply_from = 0
    rotation.resume()
  end

  # AWTRIX owns all buttons and the dial. Only a physical hold starts capture.
  def on_assistant(trigger)
    if trigger != "knob" || self.deadline != 0 return end
    if self.radio && (self.service == nil || self.mic.smoke("ready", nil) == "")
      return self.show_reply("NO HOST", "error")
    end
    if !self.radio && self.paired && (self.good_at == nil || now_ms() - self.good_at > 9000)
      return self.show_reply("NO HOST", "error")
    end
    if self.mic == nil return self.show_reply("NO MIC", "error") end
    self.visible = true
    self.failures = 0
    self.mode = "listening"
    self.reply_from = 0
    self.deadline = now_ms() + 45000
    rotation.pause()
    self.mic.record({"silence": 1000, "max": 20}, / clip, code -> self.heard(clip, code))
  end

  def heard(clip, code)
    if !self.visible || self.mode != "listening" return end
    if clip == nil
      return self.fail(code == -1 ? "NO SPEECH" : "MIC ERROR")
    end
    self.mode = "thinking"
    if self.radio
      if self.mic.smoke("clip", clip.id) != "OK" return self.fail("ASK AGAIN") end
      self.deadline = now_ms() + 245000
      return
    end
    self.mic.send(clip, self.base + "/audio",
      {"as":"raw", "headers":self.headers, "timeout":12},
      / body, status -> self.sent(body, status))
  end

  def sent(body, status)
    if !self.visible || self.deadline == 0 return end
    if status == 409 return self.fail(self.paired ? "HOST BUSY" : "MAC BUSY") end
    if status == 401 return self.fail("CHECK KEY") end
    if status != 202 || body == nil || size(body) != 36
      return self.fail(self.paired ? "CHECK HOST" : "CHECK MAC")
    end
    self.turn = body
    self.deadline = now_ms() + 360000
    self.poll()
  end

  def fail(message)
    self.turn = ""
    self.deadline = 0
    self.show_reply(message, "error")
  end

  def loop()
    if self.deadline != 0 && now_ms() >= self.deadline
      if self.link != nil self.mic.smoke("cancel", nil) end
      self.fail(self.radio || self.paired ? "CHECK HOST" : "CHECK MAC")
    end
    if self.mode == "reply" || self.mode == "error"
      if self.reply_done()
        self.mode = "idle"
        self.reply_from = 0
        if self.visible rotation.resume() end
      end
    end
    if self.pending != "" && self.mode == "idle" && self.deadline == 0
      if self.visible && self.motion && self.jump_from == 0 self.jump_from = now_ms() end
      if self.jump_from == 0 || !self.visible || now_ms() - self.jump_from >= 1300
        var banner = {"text": self.pending, "wakeup": true}
        # The alert uses the clock's Alerts volume and plays once, never from draw().
        if self.chirp && sound.can("rtttl")
          banner["sound"] = {"rtttl":"smoke:d=16,o=5,b=200:b,e6"}
        end
        if notify(banner) self.pending = "" end
      end
    end
    self.poll()
  end

  def poll()
    if self.radio return self.start_radio() end
    if self.fetching || (self.deadline != 0 && self.turn == "") return end
    self.fetching = true
    http.get(self.base + "/state", / body, status -> self.got_state(body, status),
             {"headers":self.headers, "timeout":3})
  end

  def got_state(body, status)
    self.fetching = false
    if self.deadline != 0 && self.turn == "" return end
    if status != 200 || body == nil
      if self.paired return self.unavailable() end
      self.failures += 1
      if self.failures == 3 && self.visible
        self.fail(status == 401 ? "CHECK KEY" : "CHECK MAC")
      end
      return
    end
    var data = nil
    try
      data = json.load(body)
    except ..
      if self.paired self.unavailable() end
      return
    end
    if !isinstance(data, map)
      if self.paired self.unavailable() end
      return
    end
    if self.paired
      if data.find("host") != self.host || data.find("live") != self.home_live ||
         (self.turn == "" && data.find("ready") != true)
        return self.unavailable()
      end
      if self.good_at == nil
        # A returning host may still be showing an old answer or inbox.
        self.shown_seq = data.find("seq")
        self.unread = -1
        self.pending = ""
      end
      self.good_at = now_ms()
    end
    self.failures = 0
    var count = data.find("unread", 0)
    var notice = data.find("notice", "")
    if type(count) != "int" || type(notice) != "string" return end
    if count < 0 return end
    # Establish a baseline on reload. Never chirp just for old unread messages.
    if count == 0 || count < self.unread
      self.pending = ""
      self.jump_from = 0
    elif self.unread >= 0 && (count > self.unread || notice != self.notice)
      self.pending = self.clean(notice)
      if self.pending == "" self.pending = self.unread_label(count) end
      self.jump_from = self.visible && self.motion && self.mode == "idle" ? now_ms() : 0
    end
    self.unread = count
    self.notice = notice
    var mode = data.find("state")
    var words = data.find("text", "")
    var seq = data.find("seq")
    if type(words) != "string" || seq == nil return end
    if self.turn != "" && data.find("turn") != self.turn return end
    if mode == "reply" || mode == "error"
      if seq == self.shown_seq return end
      self.shown_seq = seq
      var speak = self.turn != "" && mode == "reply" && self.visible
      self.turn = ""
      self.deadline = 0
      if self.visible
        self.show_reply(words, mode)
        if speak && store.get("speak", false) && sound.can("speech")
          var spoken = size(words) <= 512 ? words : self.take(self.clean(words), 500)
          sound.play({"speech":spoken})
        end
      end
    elif mode == "listening" || mode == "thinking" || mode == "idle"
      if self.turn == "" && (mode != "idle" || self.reply_from == 0)
        if self.reply_from != 0 && self.visible rotation.resume() end
        self.reply_from = 0
        self.mode = mode
      end
    end
  end

  def show_reply(words, next_mode)
    self.mode = next_mode
    self.lines = self.wrap(self.clean(words))
    if self.visible rotation.pause() end
    self.reply_from = now_ms()
  end

  def reply_done()
    if self.reply_from == 0 return false end
    var elapsed = now_ms() - self.reply_from
    var pages = (size(self.lines) + 1) / 2
    if pages <= 1 return elapsed >= 3400 end
    return elapsed >= pages * self.page_ms
  end

  def draw()
    clear()
    if self.mode == "reply" || self.mode == "error"
      self.draw_reply()
      return
    end
    var t = self.motion ? now_ms() : 0
    var y = 1
    if self.motion && self.mode == "idle"
      var bob = (t / 1000) % 4
      if bob == 1 y = 0 elif bob == 3 y = 2 end
    end
    var blink = self.motion && t % 4100 >= 3950
    if self.mode == "listening"
      self.face(17, 0, 0, false)
      var level = self.mic == nil ? 0 : self.mic.level()
      var bar = min(26, 2 + level / 12)
      rect_fill(26 - bar, 15, bar * 2, 1, 0x48D6FF)
    elif self.mode == "thinking"
      self.face(17, 1, 1, blink)
      for i: 0 .. 2
        var active = !self.motion || i == (t / 240) % 3
        rect_fill(38 + 4 * i, active ? 5 : 6, 2, 2, active ? 0xFF9171 : 0x743E38)
      end
    elif self.unread > 0
      self.draw_unread(t, y, blink)
    else
      self.idle(t % 32000, y, blink)
    end
  end

  def draw_reply()
    var pages = (size(self.lines) + 1) / 2
    var i = 2 * min(pages - 1, (now_ms() - self.reply_from) / self.page_ms)
    var tint = self.mode == "error" ? 0xFF6359 : 0xFFFFFF
    if i + 1 >= size(self.lines)
      self.draw_centered(self.lines[i], 10, tint)
    else
      self.draw_centered(self.lines[i], 6, tint)
      self.draw_centered(self.lines[i+1], 14, tint)
    end
  end

  def draw_unread(t, y, blink)
    var age = t - self.jump_from
    if self.motion && self.jump_from > 0 && age >= 0 && age < 1300
      # Two quick hops while the envelope flies in and pops open.
      y = (age % 500) < 200 ? 0 : 2
      self.face(0, y, 1, false)
      var x = max(29, 42 - age / 32)
      var top = age < 620 ? 5 : 7
      rect_fill(x, top, 10, 6, 0xFFAD59)
      if age >= 620
        line(x, top, x + 4, top - 4, 0xFFAD59)
        line(x + 5, top - 4, x + 9, top, 0xFFAD59)
        rect_fill(x + 1, top - 2, 8, 4, 0xEEF1FF)
        line(x + 2, top - 1, x + 6, top - 1, 0x687AAB)
        self.spark(44, 5, 0xFFF19F)
      else
        line(x - 4, 6, x - 2, 6, 0xF98463)
        pixel(x - 2, 9, 0xF98463)
      end
      line(x + 1, top + 1, x + 4, top + 3, 0x96452B)
      line(x + 5, top + 3, x + 8, top + 1, 0x96452B)
      return
    end
    self.face(0, y, 0, blink)
    var x = self.unread > 9 ? 20 : 23
    self.letters(x, 5, self.digits[min(9, self.unread) - 1], 0xFFF3C8)
    if self.unread > 9
      line(x + 6, 7, x + 10, 7, 0xFFF3C8)
      line(x + 8, 5, x + 8, 9, 0xFFF3C8)
      x += 6
    end
    self.letters(x + 8, 17, self.word_new, 0xFFB54F)
  end

  def letters(x, w, rows, tint)
    for y: 0 .. 6
      var mask = rows[y]
      for i: 0 .. w-1
        if (mask & (1 << i)) != 0 pixel(x + w - 1 - i, 4 + y, tint) end
      end
    end
  end

  def unread_label(count)
    return count > 9 ? "9+ NEW" : str(count) + " NEW"
  end

  def draw_centered(words, baseline, tint)
    if words == "" return end
    var x = 1 + (50 - text_ink_width(words)) / 2
    if x < 1 x = 1 end
    text(x, baseline, words, tint)
  end

  def idle(t, y, blink)
    var look = 0
    if t >= 4000 && t < 7000
      # A little headphone bounce and two notes.
      var beat = (t - 4000) % 1500
      y = beat % 500 < 200 ? 0 : 2
      var x = 38 + beat / 340
      var top = 8 - beat / 210
      line(x + 2, top, x + 2, top + 4, 0xFF9171)
      rect_fill(x, top + 4, 3, 2, 0xFF9171)
      line(x + 3, top, x + 4, top + 1, 0xFF9171)
      look = 1
    elif t >= 12000 && t < 15000
      # Glance back at a drifting trail of vapor.
      var drift = (t - 12000) / 300
      var x = 13 - drift
      var top = 10 - drift / 2
      rect_fill(x, top, 3, 2, 0xBBC7E7)
      pixel(x + 1, top - 1, 0xEEF1FF)
      pixel(x - 2, top + 2, 0x7885A8)
      if drift > 4 pixel(x + 5, top + 3, 0xBBC7E7) end
      look = -1
    elif t >= 20000 && t < 23000
      var step = (t - 20000) / 375
      self.spark(38 + step, 6, 0xFFF19F)
      if step % 2 == 0 pixel(41 + step, 9, 0xFF9171) end
      look = 1
    elif t >= 27000 && t < 30000
      blink = true
      y = 2
      var top = 7 - ((t - 27000) / 300) % 5
      line(9, top, 12, top, 0x92BCFF)
      line(12, top, 9, top + 3, 0x92BCFF)
      line(9, top + 3, 12, top + 3, 0x92BCFF)
    end
    self.face(17, y, look, blink)
  end

  def spark(x, y, color)
    line(x - 1, y, x + 1, y, color)
    line(x, y - 2, x, y + 2, color)
  end

  def face(ox, oy, look, blink)
    for y: 0 .. 13
      var row = self.cloud[y]
      for x: 0 .. 17
        var c = row[x]
        if c != "." pixel(ox + x, oy + y, self.palette[c]) end
      end
    end
    self.eye(ox + 5 + look, oy + 5, blink)
    self.eye(ox + 10 + look, oy + 5, blink)
  end

  def eye(x, y, blink)
    if blink
      line(x, y + 2, x + 2, y + 2, 0x12121B)
      return
    end
    rect_fill(x, y, 3, 4, 0x12121B)
    pixel(x, y, 0x565568)
    pixel(x + 2, y, 0x565568)
    pixel(x, y + 3, 0x565568)
    pixel(x + 2, y + 3, 0x565568)
    pixel(x + 1, y + 1, 0xFFFFFF)
  end

  def wrap(words)
    var width = 50
    var lines = []
    var current = ""
    var parts = self.words_of(words)
    if size(parts) == 0 return [""] end
    for i: 0 .. size(parts) - 1
      var piece = parts[i]
      var candidate = current == "" ? piece : current + " " + piece
      if text_ink_width(candidate) <= width
        current = candidate
      else
        if current != "" lines.push(current) end
        if text_ink_width(piece) <= width
          current = piece
        else
          current = ""
          for j: 0 .. size(piece)-1
            if text_ink_width(current + piece[j]) > width
              lines.push(current)
              current = ""
            end
            current += piece[j]
          end
        end
      end
    end
    if current != "" lines.push(current) end
    if size(lines) == 0 return [""] end
    return lines
  end

  def words_of(words)
    var parts = []
    var current = ""
    if size(words) == 0 return parts end
    for i: 0 .. size(words) - 1
      var ch = words[i]
      if ch == " "
        if current != "" parts.push(current) end
        current = ""
      else
        current += ch
      end
    end
    if current != "" parts.push(current) end
    return parts
  end

  def take(words, count)
    var out = ""
    if count <= 0 return out end
    var last = count - 1
    if last >= size(words) last = size(words) - 1 end
    for i: 0 .. last
      out += words[i]
    end
    return out
  end

  def clean(words)
    var out = ""
    var prev_space = true
    if type(words) != "string" || size(words) == 0 return "" end
    for i: 0 .. size(words)-1
      var mapped = self.alphabet.find(words[i], " ")
      if mapped != " " || !prev_space out += mapped end
      prev_space = mapped == " "
    end
    return out
  end
end

return SmokeOS()

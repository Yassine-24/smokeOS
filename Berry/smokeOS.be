# @name    smokeOS
# @desc    Smoke assistant for the 52x16 clock. The Mac app keeps speech and Slack.
# @version 1.1
# @author  smokeOS
# @needs   voice
# @display 52x16
# @config  speak bool "Speak dial replies" default=false
# @secret  clock label="smokeOS clock key" hosts=127.0.0.1

import json

class SmokeOS
  var mode, reply, notice, unread, lines, reply_from
  var fetching, jump_from, last_unread, base, headers, shown_seq
  var mic, turn, deadline, visible, pending, alphabet, failures

  def init()
    self.mode = "idle"
    self.reply = ""
    self.notice = ""
    self.unread = 0
    self.lines = [""]
    self.reply_from = 0
    self.fetching = false
    self.jump_from = 0
    self.last_unread = 0
    self.shown_seq = -1
    self.visible = false
    self.pending = ""
    self.turn = ""
    self.deadline = 0
    self.failures = 0
    # The upload helper sets the LAN host here and in @secret together.
    self.base = "http://127.0.0.1:8766/smokeos"
    self.headers = {}
    self.mic = nil
    if self.base != "http://127.0.0.1:8766/smokeos"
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
    self.poll()
  end

  def on_show()
    self.visible = true
    self.poll()
  end

  def on_hide()
    self.visible = false
    if self.mic != nil self.mic.cancel() end
    self.turn = ""
    self.deadline = 0
    self.mode = "idle"
    self.reply_from = 0
    rotation.resume()
  end

  # AWTRIX owns all buttons and the dial. Only a physical hold starts capture.
  def on_assistant(trigger)
    if trigger != "knob" || self.deadline != 0 return end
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
    self.mic.send(clip, self.base + "/audio",
      {"as":"raw", "headers":self.headers, "timeout":12},
      / body, status -> self.sent(body, status))
  end

  def sent(body, status)
    if !self.visible || self.deadline == 0 return end
    if status == 409 return self.fail("MAC BUSY") end
    if status == 401 return self.fail("CHECK KEY") end
    if status != 202 || body == nil || size(body) != 36
      return self.fail("CHECK MAC")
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
      self.fail("CHECK MAC")
    end
    if self.mode == "reply" || self.mode == "error"
      if self.reply_done()
        self.mode = "idle"
        self.reply_from = 0
        if self.visible rotation.resume() end
      end
    end
    if self.pending != "" && self.mode == "idle" && self.deadline == 0
      notify({"text": self.clean(self.pending), "hold": false, "wakeup": true})
      self.pending = ""
    end
    self.poll()
  end

  def poll()
    if self.fetching || (self.deadline != 0 && self.turn == "") return end
    self.fetching = true
    http.get(self.base + "/state", / body, status -> self.got_state(body, status),
             {"headers":self.headers})
  end

  def got_state(body, status)
    self.fetching = false
    if self.deadline != 0 && self.turn == "" return end
    if status != 200 || body == nil
      self.failures += 1
      if self.failures == 3 && self.visible
        self.fail(status == 401 ? "CHECK KEY" : "CHECK MAC")
      end
      return
    end
    self.failures = 0
    var data = nil
    try
      data = json.load(body)
    except ..
      return
    end
    if !isinstance(data, map) return end
    var count = data.find("unread", 0)
    var notice = data.find("notice", "")
    if type(count) != "int" || type(notice) != "string" return end
    if count > self.last_unread || (count > 0 && notice != self.notice)
      self.jump_from = now_ms()
      self.pending = notice
    end
    if count == 0 self.pending = "" end
    self.last_unread = count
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
    self.reply = words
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
    return elapsed >= 1200 + (pages - 1) * 960 + 1440
  end

  def visible_lines()
    var elapsed = now_ms() - self.reply_from
    var pages = (size(self.lines) + 1) / 2
    var page = 0
    if pages > 1 && elapsed >= 1200
      page = (elapsed - 1200) / 960
      if page > pages - 1 page = pages - 1 end
    end
    var start = page * 2
    var first = start < size(self.lines) ? self.lines[start] : ""
    var second = start + 1 < size(self.lines) ? self.lines[start + 1] : ""
    return [first, second]
  end

  def draw()
    clear()
    if self.mode == "reply" || self.mode == "error"
      self.draw_reply()
      return
    end
    if self.unread > 0 && self.mode == "idle"
      self.draw_unread()
      return
    end
    self.draw_face(19, self.face_y(), self.mode)
    if self.mode == "listening"
      var level = self.mic == nil ? 0 : self.mic.level()
      var bar = 2 + level / 12
      rect_fill(26 - bar, 15, bar * 2, 1, 0x00AAFF)
    end
  end

  def draw_reply()
    var pair = self.visible_lines()
    var tint = self.mode == "error" ? 0xFF4040 : 0xFFFFFF
    if pair[1] == ""
      self.draw_centered(pair[0], 10, tint)
    else
      self.draw_centered(pair[0], 6, tint)
      self.draw_centered(pair[1], 14, tint)
    end
  end

  def draw_unread()
    self.draw_face(1, self.face_y(), "idle")
    var label = self.unread_label()
    var x = 18 + (33 - text_ink_width(label)) / 2
    text(x, 10, label, 0xFFB020)
  end

  def unread_label()
    if self.unread <= 0 return "" end
    if self.unread == 1 return "1 NEW" end
    if self.unread > 9 return "9+ NEW" end
    return str(self.unread) + " NEW"
  end

  def draw_centered(words, baseline, tint)
    if words == "" return end
    var x = 1 + (50 - text_ink_width(words)) / 2
    if x < 1 x = 1 end
    text(x, baseline, words, tint)
  end

  def face_y()
    var t = now_ms()
    if self.jump_from > 0
      var step = (t - self.jump_from) / 120
      if step >= 0 && step <= 10
        if step <= 2 return 1 end
        if step <= 5 return 0 end
        if step <= 7 return 1 end
        return 2
      end
    end
    if self.mode == "idle" || self.mode == "listening"
      var phase = (t / 1200) % 4
      if phase == 1 return 1 end
      if phase == 3 return 3 end
    end
    return 2
  end

  def draw_face(ox, oy, expression)
    var rows = [
      "....BBBBBB....",
      "...B......B...",
      "..B.WWWWWW.B..",
      ".OO.WWWWWW.OO.",
      "OO.WWWWWWWW.OO",
      "OO.WWWWWWWW.OO",
      "OO.WWWWWWWW.OO",
      "OO.WWWWWWWW.OO",
      ".O.WWWWWWWW.O.",
      "..WWWWWWWWWW..",
      "...WWWWWWWW...",
      "....WWWWWW...."
    ]
    for y: 0 .. 11
      var row = rows[y]
      for x: 0 .. 13
        var mark = row[x]
        if mark == "W" pixel(ox + x, oy + y, 0xF2F4FA)
        elif mark == "O" pixel(ox + x, oy + y, 0xE87A62)
        elif mark == "B" pixel(ox + x, oy + y, 0xE8846C)
        end
      end
    end
    var tick = now_ms() / 120
    var blink = expression != "error" && (tick % 32 == 0 || tick % 32 == 1)
    var look = 0
    if expression == "thinking" look = ((tick / 8) % 3) - 1 end
    if expression == "error"
      pixel(ox + 4, oy + 5, 0x121012) pixel(ox + 5, oy + 6, 0x121012) pixel(ox + 4, oy + 7, 0x121012)
      pixel(ox + 8, oy + 5, 0x121012) pixel(ox + 9, oy + 6, 0x121012) pixel(ox + 8, oy + 7, 0x121012)
    elif blink
      pixel(ox + 4 + look, oy + 6, 0x121012) pixel(ox + 5 + look, oy + 6, 0x121012)
      pixel(ox + 8 + look, oy + 6, 0x121012) pixel(ox + 9 + look, oy + 6, 0x121012)
    else
      for y: 5 .. 7
        pixel(ox + 4 + look, oy + y, 0x121012) pixel(ox + 5 + look, oy + y, 0x121012)
        pixel(ox + 8 + look, oy + y, 0x121012) pixel(ox + 9 + look, oy + y, 0x121012)
      end
      pixel(ox + 5 + look, oy + 5, 0xFFFFFF)
      pixel(ox + 9 + look, oy + 5, 0xFFFFFF)
    end
    if expression == "idle" || expression == "listening" || self.unread > 0
      var note_x = ox + 15
      var note_y = oy + 2 + ((tick % 16) < 8 ? 0 : 1)
      if note_x < 51
        pixel(note_x, note_y, 0xE87A62)
        pixel(note_x, note_y + 1, 0xE8846C)
      end
    end
    if expression == "idle" && self.unread == 0
      var puff_x = ox - 2
      var puff_y = oy + 8 - ((tick % 16) / 4)
      if puff_x >= 0 && puff_y >= 0 && puff_y < 16
        pixel(puff_x, puff_y, 0xCED4E0)
      end
    end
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

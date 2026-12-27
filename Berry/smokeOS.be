# @name    smokeOS
# @desc    Smoke assistant for the 52x16 clock. The Mac app keeps speech and Slack.
# @version 1.0
# @author  smokeOS
# @ondemand
# @needs   voice
# @display 52x16
# @config  mac_url text "Mac smokeOS URL" default="http://127.0.0.1:8766/smokeos/state" maxlen=160 hint="JSON state from the Mac app or the demo server. Use the Mac LAN address on the TC002."

import json

class SmokeOS
  var mode, reply, notice, unread, lines, line_at, reply_from
  var fetching, jump_from, last_unread, mac_url, event_url, asked
  var shown_seq, server_mode, server_text

  def init()
    self.mode = "idle"
    self.reply = ""
    self.notice = ""
    self.unread = 0
    self.lines = [""]
    self.line_at = 0
    self.reply_from = 0
    self.fetching = false
    self.jump_from = 0
    self.last_unread = 0
    self.mac_url = store.get("mac_url", "http://127.0.0.1:8766/smokeos/state")
    self.event_url = self.event_address(self.mac_url)
    self.asked = false
    self.shown_seq = -1
    self.server_mode = ""
    self.server_text = ""
  end

  def setup()
    self.poll()
  end

  def on_show()
    self.asked = false
    self.poll()
  end

  def on_assistant(trigger)
    self.mode = "listening"
    self.reply = ""
    self.lines = [""]
    self.reply_from = 0
    self.asked = true
    self.tell_mac(trigger)
  end

  def on_button(btn)
    if btn != "select" return false end
    if self.unread > 0 && self.notice != "" && self.mode == "idle"
      self.show_reply(self.notice, "reply")
      return true
    end
    if self.mode == "reply" || self.mode == "error"
      self.mode = "idle"
      self.reply_from = 0
      return true
    end
    return false
  end

  def loop()
    self.poll()
    if self.mode == "reply" || self.mode == "error"
      if self.reply_done()
        self.mode = "idle"
        self.reply_from = 0
      end
    end
  end

  def poll()
    if self.fetching return end
    self.fetching = true
    http.get(self.mac_url, / body, status -> self.got_state(body, status))
  end

  def got_state(body, status)
    self.fetching = false
    if status != 200 || body == nil return end
    var data = nil
    try
      data = json.load(body)
    except ..
      return
    end
    if !isinstance(data, map) return end
    var next_mode = data.find("state", self.mode)
    var next_text = data.find("text", "")
    var next_unread = data.find("unread", 0)
    var next_notice = data.find("notice", "")
    if type(next_unread) != "int" next_unread = 0 end
    if type(next_text) != "string" next_text = "" end
    if type(next_notice) != "string" next_notice = "" end
    if type(next_mode) != "string" next_mode = self.mode end
    if next_unread > self.last_unread
      self.jump_from = now_ms()
      if next_notice != ""
        notify({"text": self.clean(next_notice), "hold": false, "wakeup": true})
      end
    end
    self.last_unread = next_unread
    self.unread = next_unread
    self.notice = next_notice
    var next_seq = data.find("seq")
    if next_mode == "listening" || next_mode == "thinking" || next_mode == "idle"
      self.mode = next_mode
      if next_mode != "idle" self.reply_from = 0 end
    elif next_mode == "reply" || next_mode == "error"
      var fresh = false
      if next_seq != nil
        fresh = next_seq != self.shown_seq
      else
        fresh = next_mode != self.server_mode || next_text != self.server_text
      end
      if fresh
        self.show_reply(next_text, next_mode)
        if next_seq != nil self.shown_seq = next_seq end
      end
    end
    self.server_mode = next_mode
    self.server_text = next_text
  end

  def tell_mac(trigger)
    var payload = json.dump({"event": "assistant", "trigger": trigger})
    http.post(self.event_url, payload, / body, status -> self.asked_ok(status),
              {'headers': {'Content-Type': 'application/json'}})
  end

  def asked_ok(status)
    if status != 200 && self.mode == "listening"
      self.show_reply("MAC OFFLINE", "error")
    end
  end

  def show_reply(words, next_mode)
    self.reply = words
    self.mode = next_mode
    self.lines = self.wrap(self.clean(words))
    self.line_at = 0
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
          var rest = piece
          while text_ink_width(rest) > width && size(rest) > 1
            var cut = size(rest) - 1
            while cut > 1 && text_ink_width(self.take(rest, cut)) > width
              cut -= 1
            end
            lines.push(self.take(rest, cut))
            rest = self.drop(rest, cut)
          end
          current = rest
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

  def drop(words, count)
    var out = ""
    if count >= size(words) return out end
    for i: count .. size(words) - 1
      out += words[i]
    end
    return out
  end

  def clean(words)
    var allowed = " ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.,:!?-/'+#"
    var lower = "abcdefghijklmnopqrstuvwxyz"
    var upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    var out = ""
    var prev_space = true
    if type(words) != "string" || size(words) == 0 return "" end
    for i: 0 .. size(words) - 1
      var ch = words[i]
      var mapped = ch
      for j: 0 .. 25
        if lower[j] == ch mapped = upper[j] end
      end
      if mapped == "\n" || mapped == "\t" mapped = " " end
      var keep = false
      for k: 0 .. size(allowed) - 1
        if allowed[k] == mapped keep = true end
      end
      if !keep mapped = " " end
      if mapped == " "
        if !prev_space out += " " end
        prev_space = true
      else
        out += mapped
        prev_space = false
      end
    end
    if size(out) > 0 && out[size(out) - 1] == " "
      out = self.take(out, size(out) - 1)
    end
    return out
  end

  def event_address(url)
    var needle = "/smokeos/state"
    var at = -1
    if size(url) >= size(needle)
      for i: 0 .. size(url) - size(needle)
        if self.take(self.drop(url, i), size(needle)) == needle at = i end
      end
    end
    if at < 0 return url end
    return self.take(url, at) + "/smokeos/event"
  end
end

return SmokeOS()

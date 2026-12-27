# @name    smokeOS Busy Clock
# @desc    25 minutes of work, 5 minutes of rest. Tap Select to start, pause or resume.
# @version 1.0
# @author  smokeOS
# @display 52x16
# @config  dial bool "Use dial instead of Select (disables voice hold here)" default=false

# A regular app keeps its state and loop when another app is shown.
class BusyClock
  var work, phase, started, left_ms, wipe, dial, short_press
  var digits, busy, rest, start_label, pause_label, left_label, check

  def init()
    self.work = true
    self.phase = "ready"
    self.short_press = false
    # PixelFontCompact and AwtrixRenderer masks, one integer per row, MSB left.
    self.digits = [
      [14, 17, 17, 17, 17, 17, 14],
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
    self.busy = [25909, 21829, 25890, 21778, 26466]
    self.rest = [26423, 21570, 26146, 21522, 22370]
    self.start_label = [225895, 271698, 141154, 75090, 402770]
    self.pause_label = [402743, 349508, 423206, 283924, 284519]
    self.left_label = [18295, 17474, 18018, 17474, 30530]
    self.check = [3, 6, 12, 536, 816, 480, 192]
  end

  def setup()
    self.dial = store.get("dial", false)
  end

  def seconds()
    return self.work ? 1500 : 300
  end

  def advance()
    self.work = !self.work
    self.phase = "ready"
  end

  def tick(now)
    if self.phase == "running" && now - self.started >= self.left_ms
      self.phase = "done"
      self.wipe = self.started + self.left_ms
    end
    if self.phase == "done" && now - self.wipe >= 2000 self.advance() end
  end

  def toggle(now)
    self.tick(now)
    if self.phase == "done"
      self.advance()
    elif self.phase == "running"
      # The Swift timer freezes the whole second shown on screen.
      self.left_ms = ((self.left_ms - (now - self.started) + 999) / 1000) * 1000
      self.phase = "paused"
    else
      if self.phase == "ready"
        self.left_ms = self.seconds() * 1000
        self.wipe = now
      else
        self.wipe = now - 420
      end
      self.started = now
      self.phase = "running"
    end
  end

  # A held Select opens the system menu and never delivers a release.
  def on_button_event(btn, event)
    if self.dial || btn != "select" return false end
    if event == "release" self.toggle(now_ms()) end
    return true
  end

  # AWTRIX sends a hold to the owner of the press. Leave the dial free by default.
  def on_knob(event)
    if !self.dial return false end
    if event == "press"
      self.short_press = true
    elif event == "long"
      self.short_press = false
    elif event == "release"
      if self.short_press self.toggle(now_ms()) end
      self.short_press = false
    else
      return false
    end
    return true
  end

  def loop()
    self.tick(now_ms())
  end

  def mask(x, y, w, rows, color)
    for row: rows
      var bit = w - 1
      while bit >= 0
        if (row & (1 << bit)) != 0 pixel(x + w - 1 - bit, y, color) end
        bit -= 1
      end
      y += 1
    end
  end

  def ready(label)
    var gray = 0x767A84
    line(2, 2, 22, 2, gray)
    line(2, 13, 22, 13, gray)
    line(1, 3, 1, 12, gray)
    line(23, 3, 23, 12, gray)
    self.mask(5, 5, 15, label, gray)
    for i: 0 .. 3
      line(27 + i, 5 + i, 27 + i, 11 - i, 0x40DC60)
    end
    self.mask(32, 5, 19, self.start_label, 0x40DC60)
  end

  def countdown(s, label, accent)
    var panel = self.work ? 0xC41C28 : 0x08341C
    var ink = self.work ? 0xFFFFFF : accent
    rect_fill(2, 1, 21, 13, panel)
    rect_fill(1, 2, 23, 11, panel)
    self.mask(5, 5, 15, label, ink)
    self.mask(26, 2, 5, self.digits[s / 600], ink)
    self.mask(32, 2, 5, self.digits[(s / 60) % 10], ink)
    pixel(38, 3, ink)
    pixel(38, 7, ink)
    self.mask(40, 2, 5, self.digits[(s % 60) / 10], ink)
    self.mask(46, 2, 5, self.digits[s % 10], ink)
    var caption = self.work ? 0xFFD2D2 : accent
    if self.phase == "paused"
      self.mask(32, 10, 19, self.pause_label, caption)
    else
      self.mask(32, 10, 15, self.left_label, caption)
    end
    var duration = self.seconds()
    var lit = (13 * s + duration / 2) / duration
    for i: 0 .. 12
      rect_fill(4 * i, 15, 3, 1, i < lit ? accent : 0x2A2C34)
    end
  end

  def draw()
    clear()
    var now = now_ms()
    self.tick(now)
    var label = self.work ? self.busy : self.rest
    if self.phase == "ready"
      self.ready(label)
      return
    end
    var elapsed = now - self.wipe
    if self.phase == "done"
      var cols = (min(elapsed, 420) * 52 + 210) / 420
      rect_fill(0, 0, max(1, cols), 16, self.work ? 0xC41C28 : 0x108038)
      if elapsed > 147 self.mask(5, 3, 10, self.check, 0xFFFFFF) end
      if elapsed > 294 self.mask(22, 5, 15, label, 0xFFFFFF) end
      return
    end
    var accent = self.work ? 0xE83038 : 0x30DC60
    var left = self.left_ms
    if self.phase == "running" left -= now - self.started end
    self.countdown((left + 999) / 1000, label, accent)
    if self.phase == "running" && elapsed < 420
      rect_fill(min(51, (elapsed * 52 + 210) / 420), 0, 1, 16, accent)
    end
  end
end

return BusyClock()

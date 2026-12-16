using Toybox.Application as App;
using Toybox.Graphics;
using Toybox.Math;
using Toybox.WatchUi as Ui;
using Hass;
using Utils;

// Classic single-entity view (pre-redesign layout):
// one full-screen card per entity with a centered icon and the
// entity name below it.  Reuses EntityListController and
// EntityListDelegate from EntityListView.mc for navigation and
// input handling.
class EntityCardView extends Ui.View {
  // Free heap that has to remain beyond the icon itself for drawIcon() to
  // load one: the free heap is rarely in one piece.
  const ICON_SPARE = 1000;

  hidden var _mController;
  hidden var _mLastIndex;
  hidden var _mShowBar;
  // The controller's level count at the last redraw, see shouldShowBar().
  (:fullmem)
  hidden var _mLastLevel;
  // The height of an entity icon, for the group header above it (see
  // iconHeight()); null until measured.
  (:fullmem)
  hidden var _mIconHeight;

  function initialize(controller) {
    View.initialize();
    _mController = controller;
    _mLastIndex = null;
    _mShowBar = false;
  }

  function onLayout(dc) {
    setLayout([]);
  }

  // Not while the background refresh's states are fresh: they are what
  // this refresh would fetch (see Hass.isBackgroundFresh()).
  (:fullmem :bgrefresh)
  function onShow() {
    if (Utils.getProperty("refresh", false) && !Hass.isBackgroundFresh()) {
      Hass.refreshAllEntities(true);
    }
  }

  // The devices without the background refresh, the 64 KB ones included
  // (see monkey.jungle).
  (:nobgrefresh)
  function onShow() {
    if (Utils.getProperty("refresh", false)) {
      Hass.refreshAllEntities(true);
    }
  }

  function onHide() {
    // Drop the pending bar hide so it cannot fire on a view that is gone.
    // The bar goes with it: left on, it would stay up for good, as nothing
    // reschedules its hide until the index changes again.
    Scheduler.cancel(:pageBar);
    _mShowBar = false;
  }

  (:lowmem)
  function drawNoEntityText(dc) {
    var vh = dc.getHeight();
    var vw = dc.getWidth();

    var cvh = vh / 2;
    var cvw = vw / 2;

    // Adjust sad smiley position for rectangular screens
    var iconVertPosition = Utils.isRectangularScreen() ? 0.25 : 0.3;

    var SmileySad = Ui.loadResource(Rez.Drawables.SmileySad);

    dc.drawBitmap(
      cvw - (SmileySad.getHeight() / 2),
      (vh * iconVertPosition) - (SmileySad.getHeight() / 2),
      SmileySad
    );

    var font = Graphics.FONT_MEDIUM;
    var text = Ui.loadResource(Rez.Strings.NoEntities);
    text = Graphics.fitTextToArea(text, font, vw * 0.9, vh * 0.9, true);

    // Adjust text position for rectangular screens
    if (Utils.isRectangularScreen()) {
      dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
      dc.drawText(cvw, vh * 0.4, font, text, Graphics.TEXT_JUSTIFY_CENTER);
    } else {
      dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
      dc.drawText(cvw, cvh, font, text, Graphics.TEXT_JUSTIFY_CENTER);
    }
  }

  // The empty state of both entity views, as drawNoEntityText() above
  // draws it, with `text` below the smiley: "No entities configured" at the
  // root, "Empty group" in a group without members. Returns the smiley's
  // top, for a group header above it (drawGroupHeader()).
  (:fullmem)
  static function drawEmptyState(dc, text) {
    var vh = dc.getHeight();
    var vw = dc.getWidth();

    // Adjust sad smiley position for rectangular screens
    var iconVertPosition = Utils.isRectangularScreen() ? 0.25 : 0.3;

    var smiley = Ui.loadResource(Rez.Drawables.SmileySad);
    var top = ((vh * iconVertPosition) - (smiley.getHeight() / 2)).toNumber();

    dc.drawBitmap(vw / 2 - (smiley.getHeight() / 2), top, smiley);

    var font = Graphics.FONT_MEDIUM;
    text = Graphics.fitTextToArea(text, font, vw * 0.9, vh * 0.9, true);

    dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
    dc.drawText(vw / 2, Utils.isRectangularScreen() ? vh * 0.4 : vh / 2, font, text, Graphics.TEXT_JUSTIFY_CENTER);

    return top;
  }

  // The name of the group a view is in, with a "‹" before it - the way back
  // up (a tap on it, see EntityListDelegate.onTap()). Small (FONT_XTINY)
  // and grey, on the line right above `bottom`: the top of the card's icon
  // or of the empty state's smiley, the top of the list's middle row. As
  // wide as the screen allows there, the name truncated to fit. Where not
  // even a few letters would fit, where the line would leave the screen
  // (the card on the Instinct E) or on a device with a sub-window (the
  // Instinct's, at the top right, where the line would go), the "‹" goes
  // there alone, centred - moved down onto the screen if need be: it still
  // says "inside a group" and still marks the way up. Nothing is drawn
  // where not even that fits. The "‹" is drawn with lines: a device font
  // need not have the glyph.
  //
  // Returns where the header's tap area ends (`bottom`), or null when
  // nothing was drawn.
  (:fullmem)
  static function drawGroupHeader(dc, group, bottom) {
    var font = Graphics.FONT_XTINY;
    var fontH = dc.getFontHeight(font);
    var top = bottom - fontH - fontH / 4;
    var vw = dc.getWidth();
    // The "‹": two strokes from its tip, `arm` px up and down and to the right.
    var arm = fontH / 4;
    var space = fontH / 3;
    var x = (vw - arm) / 2;
    // Level with the middle of the letters: the font's height says little
    // about where they are, its ascent (the baseline) more.
    var y = top + Graphics.getFontAscent(font) * 2 / 3;
    if (y < arm + 4) {
      y = arm + 4;
    }
    // The top of what is drawn: the name's line, or the "‹" alone.
    var edge = top < 2 ? y - arm - 2 : top;
    // Clear of the page bar at the left edge (x 15 to 25).
    var half = vw / 2 - 30;
    var sub = LockConfirm.subscreen();
    var name = null;

    if (!Utils.isRectangularScreen()) {
      // The chord at that top - the narrowest point, as the header is in
      // the upper half - less a margin that keeps it clear of the edge and
      // of the page bar's arc.
      var r = vw / 2;
      half = Math.sqrt(r * r - (r - edge) * (r - edge)).toNumber() - 12;
    }

    // Not even the "‹" alone: at the edge, on what is below, or by the
    // sub-window (it goes below the sub-window or left of it).
    if (half < arm || y + arm + 2 > bottom
        || sub != null && y - arm - 2 <= sub.y + sub.height && x + arm + 2 >= sub.x) {
      return null;
    }

    var width = 2 * half - arm - space;
    if (sub == null && top >= 2 && width >= 3 * fontH) {
      name = Graphics.fitTextToArea(group.getRawName(), font, width, fontH, true);
      x = (vw - arm - space - dc.getTextWidthInPixels(name, font)) / 2;
    }

    dc.setColor(0xAAAAAA, Graphics.COLOR_TRANSPARENT);
    dc.setPenWidth(fontH / 12 + 1);
    dc.drawLine(x + arm, y - arm, x, y);
    dc.drawLine(x, y, x + arm, y + arm);
    dc.setPenWidth(1);
    if (name != null) {
      dc.drawText(x + arm + space, top, font, name, Graphics.TEXT_JUSTIFY_LEFT);
    }

    return bottom;
  }

  function drawEntityText(dc, entity) {
    if (entity.getState() == Hass.STATE_SENSOR && useFixedTwoLineSensorLayout()) {
      drawSensorEntityText(dc, entity);
      return;
    }

    var vh = dc.getHeight();
    var vw = dc.getWidth();

    var cvh = vh / 2;
    var cvw = vw / 2;

    var fontHeight = vh * 0.3;
    var fontWidth = vw * 0.80;

    var text = entity.getName();

    var fonts = [Graphics.FONT_MEDIUM, Graphics.FONT_TINY, Graphics.FONT_XTINY];
    var font = fonts[0];

    for (var i = 0; i < fonts.size(); i++) {
        var truncate = i == fonts.size() - 1;

        var tempText = Graphics.fitTextToArea(text, fonts[i], fontWidth, fontHeight, truncate);

        if (tempText != null) {
            text = tempText;
            font = fonts[i];
            break;
        }
    }

    // Adjust text position for rectangular screens
    if (Utils.isRectangularScreen()) {
      dc.drawText( cvw, cvh, font, text, Graphics.TEXT_JUSTIFY_CENTER);
    } else {
      dc.drawText(cvh, cvw * 1.1, font, text, Graphics.TEXT_JUSTIFY_CENTER);
    }
  }

  // Only affects the lowmem tier (see useFixedTwoLineSensorLayout()) - the
  // general loop above lets a long name and the "\n"-joined sensor value
  // wrap freely as one block of text, so a long enough name can consume
  // both available lines by itself and push the value off screen
  // entirely. Fitting the name and value to one truncated line each,
  // independently, guarantees the value is always shown.
  hidden function drawSensorEntityText(dc, entity) {
    var vh = dc.getHeight();
    var vw = dc.getWidth();
    var fontWidth = vw * 0.80;
    var gap = 4;

    var font = Graphics.FONT_TINY;
    var fontH = dc.getFontHeight(font);

    var name = Graphics.fitTextToArea(entity.getRawName(), font, fontWidth, fontH, true);
    var value = Graphics.fitTextToArea(entity.getDisplayValue(), font, fontWidth, fontH, true);

    // Each line is explicitly vertically centered on its own Y (rather
    // than relying on dc.drawText()'s default anchor for an un-justified
    // Y, which the general loop above gets away with for a single line)
    // so the two lines land symmetrically above/below the same center
    // point the general loop uses, regardless of that default's exact
    // behavior.
    var halfPitch = (fontH + gap) / 2;
    var justify = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;

    // Nudged down slightly from the general loop's center point - the
    // icon above (see drawIcon()) otherwise overlaps the top line.
    var verticalNudge = vh * 0.04;

    if (Utils.isRectangularScreen()) {
      var centerY = (vh / 2) + verticalNudge;
      dc.drawText(vw / 2, centerY - halfPitch, font, name, justify);
      dc.drawText(vw / 2, centerY + halfPitch, font, value, justify);
    } else {
      // Matches the round-screen center point the general loop above uses.
      var centerY = ((vw / 2) * 1.1) + verticalNudge;
      dc.drawText(vh / 2, centerY - halfPitch, font, name, justify);
      dc.drawText(vh / 2, centerY + halfPitch, font, value, justify);
    }
  }

  (:fullmem)
  hidden function useFixedTwoLineSensorLayout() {
    return false;
  }

  (:lowmem)
  hidden function useFixedTwoLineSensorLayout() {
    return true;
  }

  // The rest of getIconDrawable(). TYPE_SELECT (select and input_select
  // share this type)/TYPE_INPUT_NUMBER (input_number and number)/
  // TYPE_DATETIME (input_datetime, date, time and datetime) entities exist
  // on every tier (see Entity.detectExtendedType()), but their distinctive
  // icon is fullmem-only, like TYPE_GROUP's. The (:lowmem) variant gives
  // Rez.Drawables.Unknown so that build never loads the mdi bitmaps below
  // (it still carries them: resources are not filtered by annotations) -
  // the same generic icon a TYPE_SENSOR with SENSOR_OTHER gets, and any
  // other type here, on either tier.
  (:fullmem)
  hidden function fullmemOnlyIcon(entity) {
    var type = entity.getType();

    if (type == Hass.TYPE_SELECT) {
      return WatchUi.loadResource(Rez.Drawables.MdiFormatListBulleted);
    }
    if (type == Hass.TYPE_INPUT_NUMBER) {
      return WatchUi.loadResource(Rez.Drawables.MdiNumeric);
    }
    if (type == Hass.TYPE_DATETIME) {
      // By what it holds: mdi:calendar for a date, mdi:clock-outline for a
      // time, mdi:calendar-clock for both.
      var mode = DateTimeValue.modeOf(entity);
      if (mode == DateTimeValue.MODE_DATE) {
        return WatchUi.loadResource(Rez.Drawables.MdiCalendar);
      }
      if (mode == DateTimeValue.MODE_TIME) {
        return WatchUi.loadResource(Rez.Drawables.MdiClockOutline);
      }
      return WatchUi.loadResource(Rez.Drawables.MdiCalendarClock);
    }
    if (type == Hass.TYPE_GROUP) {
      return WatchUi.loadResource(Rez.Drawables.MdiFolder);
    }
    return WatchUi.loadResource(Rez.Drawables.Unknown);
  }

  (:lowmem)
  hidden function fullmemOnlyIcon(entity) {
    return WatchUi.loadResource(Rez.Drawables.Unknown);
  }

  // An entity's icon, loaded: a Home Assistant `icon` attribute (mdi:*) that
  // we have a matching bitmap for takes precedence; otherwise its type and
  // state decide, and Unknown is the last resort - never null. Both styles
  // draw it (drawIcon(), EntityListView's icon cache).
  hidden function getIconDrawable(entity) {
    var mdiDrawable = Utils.getMdiIconDrawable(entity);
    if (mdiDrawable != null) {
      return mdiDrawable;
    }

    var type = entity.getType();
    var state = entity.getState();
    var sensorClass = entity.getSensorClass();

    if (type == Hass.TYPE_LIGHT) {
      if (state == Hass.STATE_ON) { return WatchUi.loadResource(Rez.Drawables.LightOn); }
      if (state == Hass.STATE_OFF) { return WatchUi.loadResource(Rez.Drawables.LightOff); }
    } else if (type == Hass.TYPE_SWITCH) {
      if (state == Hass.STATE_ON) { return WatchUi.loadResource(Rez.Drawables.SwitchOn); }
      if (state == Hass.STATE_OFF) { return WatchUi.loadResource(Rez.Drawables.SwitchOff); }
    } else if (type == Hass.TYPE_VALVE) {
      if (state == Hass.STATE_OPEN) { return WatchUi.loadResource(Rez.Drawables.ValveOpen); }
      if (state == Hass.STATE_CLOSED) { return WatchUi.loadResource(Rez.Drawables.ValveClosed); }
    } else if (type == Hass.TYPE_INPUT_BOOLEAN) {
      if (state == Hass.STATE_ON) { return WatchUi.loadResource(Rez.Drawables.CheckboxOn); }
      if (state == Hass.STATE_OFF) { return WatchUi.loadResource(Rez.Drawables.CheckboxOff); }
    } else if (type == Hass.TYPE_AUTOMATION) {
      if (state == Hass.STATE_ON) { return WatchUi.loadResource(Rez.Drawables.AutomationOn); }
      if (state == Hass.STATE_OFF) { return WatchUi.loadResource(Rez.Drawables.AutomationOff); }
    } else if (type == Hass.TYPE_LOCK) {
      if (state == Hass.STATE_LOCKED) { return WatchUi.loadResource(Rez.Drawables.LockLocked); }
      if (state == Hass.STATE_UNLOCKED) { return WatchUi.loadResource(Rez.Drawables.LockUnlocked); }
      if (state == Hass.STATE_LOCKING || state == Hass.STATE_UNLOCKING) { return WatchUi.loadResource(Rez.Drawables.LockChanging); }
    } else if (type == Hass.TYPE_COVER) {
      if (state == Hass.STATE_OPEN) { return WatchUi.loadResource(Rez.Drawables.CoverOpen); }
      if (state == Hass.STATE_OPENING) { return WatchUi.loadResource(Rez.Drawables.CoverOpening); }
      if (state == Hass.STATE_CLOSED) { return WatchUi.loadResource(Rez.Drawables.CoverClosed); }
      if (state == Hass.STATE_CLOSING) { return WatchUi.loadResource(Rez.Drawables.CoverClosing); }
    } else if (type == Hass.TYPE_FAN) {
      if (state == Hass.STATE_ON) { return WatchUi.loadResource(Rez.Drawables.FanOn); }
      if (state == Hass.STATE_OFF) { return WatchUi.loadResource(Rez.Drawables.FanOff); }
    } else if (type == Hass.TYPE_BINARY_SENSOR) {
      if (state == Hass.STATE_ON) { return WatchUi.loadResource(Rez.Drawables.BinaryOn); }
      if (state == Hass.STATE_OFF) { return WatchUi.loadResource(Rez.Drawables.BinaryOff); }
    } else if (type == Hass.TYPE_BUTTON || type == Hass.TYPE_INPUT_BUTTON) {
      return WatchUi.loadResource(Rez.Drawables.Button);
    } else if (type == Hass.TYPE_SCRIPT) {
      return WatchUi.loadResource(Rez.Drawables.ScriptOff);
    } else if (type == Hass.TYPE_SCENE) {
      return WatchUi.loadResource(Rez.Drawables.Scene);
    } else if (type == Hass.TYPE_SENSOR) {
      if (sensorClass == Hass.SENSOR_TEMPERATURE) { return WatchUi.loadResource(Rez.Drawables.Temperature); }
      if (sensorClass == Hass.SENSOR_HUMIDITY) { return WatchUi.loadResource(Rez.Drawables.Humidity); }
      if (sensorClass == Hass.SENSOR_CO2) { return WatchUi.loadResource(Rez.Drawables.CO2); }
      if (sensorClass == Hass.SENSOR_PM) { return WatchUi.loadResource(Rez.Drawables.AirPM); }
      if (sensorClass == Hass.SENSOR_ENERGY) { return WatchUi.loadResource(Rez.Drawables.EnergyMeter); }
      if (sensorClass == Hass.SENSOR_WATER) { return WatchUi.loadResource(Rez.Drawables.WaterMeter); }
      if (sensorClass == Hass.SENSOR_GAS) { return WatchUi.loadResource(Rez.Drawables.GasMeter); }
      return WatchUi.loadResource(Rez.Drawables.Unknown);
    }

    // Select, number, date/time and group, and Unknown for the rest.
    return fullmemOnlyIcon(entity);
  }

  function drawIcon(dc, entity) {
    // Loading the icon takes Utils.iconCost bytes in one piece. With less
    // than that and a reserve free the card goes without one: better than
    // the widget ending in an Out Of Memory error, which with a long list
    // on a small watch it did - at every redraw, so at every launch.
    if (Utils.freeMemory() < Utils.iconCost + ICON_SPARE) {
      return;
    }

    var vh = dc.getHeight();
    var vw = dc.getWidth();

    var cvw = vw / 2;

    // Adjust icon position for rectangular screens
    var iconVertPosition = Utils.isRectangularScreen() ? 0.25 : 0.3;

    var drawable = getIconDrawable(entity);
    var iconX = cvw - (drawable.getHeight() / 2);
    var iconY = (vh * iconVertPosition) - (drawable.getHeight() / 2);
    Utils.drawIcon(dc, iconX, iconY, drawable, Utils.getIconTintColor(entity));
  }

  function drawPageBar(dc) {
    var numEntities = _mController.getCount();
    var currentIndex = _mController.getIndex();

    var vh = dc.getHeight();
    var vw = dc.getWidth();

    var cvh = vh / 2;
    var cvw = vw / 2;

    if (Utils.isRectangularScreen()) {
      // Rectangular screen page bar on the left side
      var barWidth = 10;
      var barHeight = vh * 0.7;
      var barX = 15;
      var barY = (vh - barHeight) / 2;

      // Draw background bar
      dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
      dc.fillRoundedRectangle(barX, barY, barWidth, barHeight, 5);

      // Calculate the active segment height and position
      var segmentHeight = barHeight / numEntities;
      var activeSegmentY = barY + (segmentHeight * currentIndex);

      // Draw active segment
      dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
      dc.fillRoundedRectangle(barX, activeSegmentY, barWidth, segmentHeight, 5);
    } else {
      // Round screen page bar
      var radius = cvh - 10;
      var attr = Graphics.ARC_COUNTER_CLOCKWISE;
      var topDegreeStart = 130;
      var bottomDegreeEnd = 230;

      // Calculate the exact size of each segment to ensure we use the full arc
      var barSize = (bottomDegreeEnd - topDegreeStart) / numEntities;

      // Calculate the start position for the current indicator
      var barStart = topDegreeStart + (barSize * currentIndex);

      // Draw the background arc
      dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
      dc.setPenWidth(10);
      dc.drawArc(cvw, cvh, radius, attr, topDegreeStart, bottomDegreeEnd);

      // Draw the current position indicator
      dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
      dc.setPenWidth(6);
      dc.drawArc(cvw, cvh, radius, attr, barStart, barStart + barSize);
    }
  }

  function onTimerDone() {
    _mShowBar = false;
    Ui.requestUpdate();
  }

  // Shows the page bar on every index change and hides it a second after
  // the last one. _mTimerActive used to guard this, but nothing ever set it,
  // so every scroll start()ed the bar timer again while it was still
  // running - which may (undocumented) raise "Too Many Timers Error" by
  // itself, and the bar timer was one of the app's timers behind issue
  // #101 anyway. Rescheduling the keyed job just moves the hide.
  (:lowmem)
  function shouldShowBar() {
    var index = _mController.getIndex();

    if (_mLastIndex != index) {
      _mShowBar = true;
      Scheduler.schedule(:pageBar, method(:onTimerDone), 1000);
    }

    _mLastIndex = index;
  }

  // The same, and on entering and leaving a group as well, where the index
  // may be 0 before and after.
  (:fullmem)
  function shouldShowBar() {
    var index = _mController.getIndex();
    var level = _mController.getLevelChanges();

    if (_mLastIndex != index || _mLastLevel != level) {
      _mShowBar = true;
      Scheduler.schedule(:pageBar, method(:onTimerDone), 1000);
    }

    _mLastIndex = index;
    _mLastLevel = level;
  }

  // The height of the entity icons - all of them have the same - for the
  // group header above the icon. drawIcon() does not tell, so one is loaded
  // once to measure it, under drawIcon()'s own memory floor.
  (:fullmem)
  hidden function iconHeight() {
    if (_mIconHeight == null && Utils.freeMemory() >= Utils.iconCost + ICON_SPARE) {
      _mIconHeight = WatchUi.loadResource(Rez.Drawables.Unknown).getHeight();
    }
    return _mIconHeight;
  }

  // As below, and inside a group with its name above the icon (or the empty
  // state's smiley, with "Empty group" below it), where it fits.
  (:fullmem)
  function onUpdate(dc) {
    View.onUpdate(dc);

    _mController.refreshEntities();

    var entity = _mController.getCurrentEntity();
    var group = _mController.getGroup();
    var pictureTop = null;

    dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
    dc.clear();

    if (entity == null) {
      pictureTop = EntityCardView.drawEmptyState(dc, group == null ? Ui.loadResource(Rez.Strings.NoEntities) : "Empty group");
    } else {
      shouldShowBar();

      Utils.logMem("card:beforeDraw", null);
      drawEntityText(dc, entity);
      drawIcon(dc, entity);
      Utils.logMem("card:afterDraw", null);

      // Where drawIcon() put the icon's top.
      if (group != null && iconHeight() != null) {
        pictureTop = (dc.getHeight() * (Utils.isRectangularScreen() ? 0.25 : 0.3) - _mIconHeight / 2).toNumber();
      }

      if (_mShowBar) {
        drawPageBar(dc);
      }
    }

    _mController.setHeaderBottom(pictureTop != null && group != null ? EntityCardView.drawGroupHeader(dc, group, pictureTop) : null);
  }

  (:lowmem)
  function onUpdate(dc) {
    View.onUpdate(dc);

    _mController.refreshEntities();

    var entity = _mController.getCurrentEntity();

    dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
    dc.clear();

    if (entity == null) {
      drawNoEntityText(dc);
      return;
    }

    shouldShowBar();

    Utils.logMem("card:beforeDraw", null);
    drawEntityText(dc, entity);
    drawIcon(dc, entity);
    Utils.logMem("card:afterDraw", null);

    if (_mShowBar) {
      drawPageBar(dc);
    }

    return;
  }
}

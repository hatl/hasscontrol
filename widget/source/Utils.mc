using Toybox.Application as App;
using Toybox.StringUtil;
using Toybox.Lang;
using Toybox.System;
using Toybox.WatchUi;

module Utils {
  // Reads the app setting `key`, or returns `defaultValue` when it is null
  // or missing. Every setting is read through here; pass the default from
  // resources/properties.xml.
  //
  // Properties.getValue() throws InvalidKeyException for a key the stored
  // settings do not have (see the SDK docs). That happens when the settings
  // predate the key: on a device after an app update that adds a setting,
  // and in the simulator when the settings file of an older build is reused
  // - the lock confirmation crashed exactly like that. A stale settings file
  // then means the default instead of a crash.
  //
  // (:glance) because the (:glance) modules OauthCredentials, OAuthClient
  // and Client read settings too.
  (:glance)
  function getProperty(key, defaultValue) {
    try {
      var value = App.Properties.getValue(key);
      return value != null ? value : defaultValue;
    } catch (e) {
      return defaultValue;
    }
  }

  function getScenesFromSettings() {
    var scenes = new [0];

    var sceneString = getProperty("scenes", "");

    if (sceneString != null && sceneString != "") {
      var chars = sceneString.toCharArray();
      var currentId = "";
      var currentName = "";

      for (var i = 0; i < chars.size(); i++) {
        var char = chars[i];

        if (char.equals(',')) {
          if (currentId.equals("")) {
            currentId = currentName;
          }

          // Prefix with scene if not done from settings
          if (currentId.find("scene.") == null) {
            currentId = "scene." + currentId;
          }

          scenes.add([currentId, currentName]);
          currentId = "";
          currentName = "";
        } else if (char.equals('=')) {
          currentId = currentName;
          currentName = "";
        } else {
          currentName += char;
        }
      }

      if (!currentName.equals("")) {
        if (currentId.equals("")) {
          currentId = currentName;
        }

        // Prefix with scene if not done from settings
        if (currentId.find("scene.") == null) {
          currentId = "scene." + currentId;
        }

        scenes.add([currentId, currentName]);
      }
    }

    // remove whitespace
    for (var sceneIndex = 0; sceneIndex < scenes.size(); sceneIndex++) {
      var sceneIdChars = scenes[sceneIndex][0].toCharArray();
      var sceneNameChars = scenes[sceneIndex][1].toCharArray();
      var sceneId = "";

      for (var i = 0; i < sceneIdChars.size(); i++) {
        if (sceneIdChars[i].equals(' ')) {
          continue;
        }
        sceneId += sceneIdChars[i];
      }

      for (var i = 0; i < sceneNameChars.size(); i++) {
        if (!sceneNameChars[i].equals(' ')) {
          break;
        }
        sceneNameChars = sceneNameChars.slice(i + 1, null);
      }
      for (var i = sceneNameChars.size() - 1; i >= 0; i--) {
        if (!sceneNameChars[i].equals(' ')) {
          break;
        }
        sceneNameChars = sceneNameChars.slice(null, i);
      }

      scenes[sceneIndex][0] = sceneId;
      scenes[sceneIndex][1] = StringUtil.charArrayToString(sceneNameChars);
    }

    return scenes;
  }

  function method(Scope, symbol) {
    return new Lang.Method(Scope, symbol);
  }

  // Lazily-built "mdi:*" (Home Assistant icon attribute) -> drawable lookup.
  // Module-level so it is shared by both the list and the classic entity views.
  // Built once on first use. Unmapped icons fall through to type/state selection.
  // Extend by adding a bitmap in drawables.xml and mapping the mdi name(s) here.
  //
  // Excluded on 64 KB widget devices (:fullmem, see monkey.jungle): the two
  // tables below cost ~9.8 KB of code+data - 15% of the whole budget - because
  // every entry is a string literal plus a dictionary-insert instruction, and
  // the built dictionary then stays on the heap for the app's lifetime.
  (:fullmem)
  var _mdiMap = null;

  (:fullmem)
  function getMdiMap() {
    if (_mdiMap == null) {
      _mdiMap = {
        "mdi:movie" => Rez.Drawables.MdiMovie,
        "mdi:movie-open" => Rez.Drawables.MdiMovie,
        "mdi:movie-outline" => Rez.Drawables.MdiMovie,
        "mdi:movie-open-outline" => Rez.Drawables.MdiMovie,
        "mdi:filmstrip" => Rez.Drawables.MdiMovie,
        "mdi:television-play" => Rez.Drawables.MdiMovie,
        "mdi:movie-off" => Rez.Drawables.MdiMovieOff,
        "mdi:movie-open-off" => Rez.Drawables.MdiMovieOff,
        "mdi:movie-off-outline" => Rez.Drawables.MdiMovieOff,
        "mdi:bluetooth" => Rez.Drawables.MdiBluetooth,
        "mdi:bluetooth-connect" => Rez.Drawables.MdiBluetooth,
        "mdi:bluetooth-audio" => Rez.Drawables.MdiBluetooth,
        "mdi:bluetooth-settings" => Rez.Drawables.MdiBluetooth,
        "mdi:music" => Rez.Drawables.MdiMusic,
        "mdi:music-note" => Rez.Drawables.MdiMusic,
        "mdi:music-circle" => Rez.Drawables.MdiMusic,
        "mdi:playlist-music" => Rez.Drawables.MdiMusic,
        "mdi:spotify" => Rez.Drawables.MdiMusic,
        "mdi:sleep" => Rez.Drawables.MdiSleep,
        "mdi:power-sleep" => Rez.Drawables.MdiSleep,
        "mdi:bed" => Rez.Drawables.MdiSleep,
        "mdi:bed-outline" => Rez.Drawables.MdiSleep,
        "mdi:bed-empty" => Rez.Drawables.MdiSleep,
        "mdi:robot-vacuum" => Rez.Drawables.MdiVacuum,
        "mdi:robot-vacuum-variant" => Rez.Drawables.MdiVacuum,
        "mdi:radiator" => Rez.Drawables.MdiRadiator,
        "mdi:heating-coil" => Rez.Drawables.MdiRadiator,
        "mdi:restart" => Rez.Drawables.MdiRestart,
        "mdi:restart-alert" => Rez.Drawables.MdiRestart,
        "mdi:reload" => Rez.Drawables.MdiRestart,
        "mdi:refresh" => Rez.Drawables.MdiRestart,
        "mdi:sync" => Rez.Drawables.MdiRestart,
        "mdi:lightbulb" => Rez.Drawables.MdiLightbulb,
        "mdi:lightbulb-outline" => Rez.Drawables.MdiLightbulb,
        "mdi:lightbulb-on" => Rez.Drawables.MdiLightbulb,
        "mdi:lightbulb-on-outline" => Rez.Drawables.MdiLightbulb,
        "mdi:lamp" => Rez.Drawables.MdiLightbulb,
        "mdi:ceiling-light" => Rez.Drawables.MdiLightbulb,
        "mdi:light-recessed" => Rez.Drawables.MdiLightbulb,
        "mdi:track-light" => Rez.Drawables.MdiLightbulb,
        "mdi:power-plug" => Rez.Drawables.MdiPowerPlug,
        "mdi:power-plug-outline" => Rez.Drawables.MdiPowerPlug,
        "mdi:power-socket" => Rez.Drawables.MdiPowerPlug,
        "mdi:power-socket-eu" => Rez.Drawables.MdiPowerPlug,
        "mdi:power" => Rez.Drawables.MdiPowerPlug,
        "mdi:toggle-switch" => Rez.Drawables.MdiPowerPlug,
        "mdi:toggle-switch-outline" => Rez.Drawables.MdiPowerPlug,
        "mdi:television" => Rez.Drawables.MdiTelevision,
        "mdi:television-classic" => Rez.Drawables.MdiTelevision,
        "mdi:monitor" => Rez.Drawables.MdiTelevision,
        "mdi:projector" => Rez.Drawables.MdiTelevision,
        "mdi:speaker" => Rez.Drawables.MdiSpeaker,
        "mdi:speaker-wireless" => Rez.Drawables.MdiSpeaker,
        "mdi:cast" => Rez.Drawables.MdiSpeaker,
        "mdi:cast-audio" => Rez.Drawables.MdiSpeaker,
        "mdi:cast-connected" => Rez.Drawables.MdiSpeaker,
        "mdi:google-home" => Rez.Drawables.MdiSpeaker,
        "mdi:soundbar" => Rez.Drawables.MdiSpeaker,
        "mdi:coffee" => Rez.Drawables.MdiCoffee,
        "mdi:coffee-outline" => Rez.Drawables.MdiCoffee,
        "mdi:coffee-maker" => Rez.Drawables.MdiCoffee,
        "mdi:fridge" => Rez.Drawables.MdiFridge,
        "mdi:fridge-outline" => Rez.Drawables.MdiFridge,
        "mdi:washing-machine" => Rez.Drawables.MdiWasher,
        "mdi:tumble-dryer" => Rez.Drawables.MdiWasher,
        "mdi:dishwasher" => Rez.Drawables.MdiWasher,
        "mdi:thermostat" => Rez.Drawables.MdiThermostat,
        "mdi:thermostat-box" => Rez.Drawables.MdiThermostat,
        "mdi:home-thermometer" => Rez.Drawables.MdiThermostat,
        "mdi:home" => Rez.Drawables.MdiHome,
        "mdi:home-outline" => Rez.Drawables.MdiHome,
        "mdi:home-assistant" => Rez.Drawables.MdiHome,
        "mdi:home-automation" => Rez.Drawables.MdiHome,
        "mdi:garage" => Rez.Drawables.MdiGarage,
        "mdi:garage-variant" => Rez.Drawables.MdiGarage,
        "mdi:garage-open" => Rez.Drawables.MdiGarage,
        "mdi:garage-open-variant" => Rez.Drawables.MdiGarage,
        "mdi:garage-alert" => Rez.Drawables.MdiGarage,
        "mdi:door" => Rez.Drawables.MdiDoor,
        "mdi:door-open" => Rez.Drawables.MdiDoor,
        "mdi:door-closed" => Rez.Drawables.MdiDoor,
        "mdi:door-closed-lock" => Rez.Drawables.MdiDoor,
        "mdi:window-closed" => Rez.Drawables.MdiWindow,
        "mdi:window-closed-variant" => Rez.Drawables.MdiWindow,
        "mdi:window-open" => Rez.Drawables.MdiWindow,
        "mdi:window-open-variant" => Rez.Drawables.MdiWindow,
        "mdi:blinds" => Rez.Drawables.MdiBlinds,
        "mdi:blinds-open" => Rez.Drawables.MdiBlinds,
        "mdi:blinds-horizontal" => Rez.Drawables.MdiBlinds,
        "mdi:roller-shade" => Rez.Drawables.MdiBlinds,
        "mdi:roller-shade-closed" => Rez.Drawables.MdiBlinds,
        "mdi:curtains" => Rez.Drawables.MdiBlinds,
        "mdi:curtains-closed" => Rez.Drawables.MdiBlinds,
        "mdi:window-shutter" => Rez.Drawables.MdiBlinds,
        "mdi:weather-night" => Rez.Drawables.MdiWeatherNight,
        "mdi:weather-night-partly-cloudy" => Rez.Drawables.MdiWeatherNight,
        "mdi:moon-waning-crescent" => Rez.Drawables.MdiWeatherNight,
        "mdi:weather-sunny" => Rez.Drawables.MdiWeatherSunny,
        "mdi:white-balance-sunny" => Rez.Drawables.MdiWeatherSunny,
        "mdi:brightness-7" => Rez.Drawables.MdiWeatherSunny,
        "mdi:weather-partly-cloudy" => Rez.Drawables.MdiWeatherSunny,
        "mdi:bell" => Rez.Drawables.MdiBell,
        "mdi:bell-outline" => Rez.Drawables.MdiBell,
        "mdi:bell-ring" => Rez.Drawables.MdiBell,
        "mdi:bell-ring-outline" => Rez.Drawables.MdiBell,
        "mdi:shield-home" => Rez.Drawables.MdiShield,
        "mdi:shield-home-outline" => Rez.Drawables.MdiShield,
        "mdi:shield-lock" => Rez.Drawables.MdiShield,
        "mdi:shield-check" => Rez.Drawables.MdiShield,
        "mdi:security" => Rez.Drawables.MdiShield,
        "mdi:shield" => Rez.Drawables.MdiShield,
        "mdi:key" => Rez.Drawables.MdiKey,
        "mdi:key-variant" => Rez.Drawables.MdiKey,
        "mdi:key-chain" => Rez.Drawables.MdiKey,
        "mdi:play" => Rez.Drawables.MdiPlay,
        "mdi:play-circle" => Rez.Drawables.MdiPlay,
        "mdi:play-circle-outline" => Rez.Drawables.MdiPlay,
        "mdi:motion-play" => Rez.Drawables.MdiPlay,
        "mdi:pause" => Rez.Drawables.MdiPause,
        "mdi:pause-circle" => Rez.Drawables.MdiPause,
        "mdi:pause-circle-outline" => Rez.Drawables.MdiPause,
        "mdi:stop" => Rez.Drawables.MdiStop,
        "mdi:stop-circle" => Rez.Drawables.MdiStop,
        "mdi:stop-circle-outline" => Rez.Drawables.MdiStop,
        "mdi:volume-high" => Rez.Drawables.MdiVolume,
        "mdi:volume-medium" => Rez.Drawables.MdiVolume,
        "mdi:volume-low" => Rez.Drawables.MdiVolume,
        "mdi:volume-source" => Rez.Drawables.MdiVolume,
        "mdi:fire" => Rez.Drawables.MdiFire,
        "mdi:fireplace" => Rez.Drawables.MdiFire,
        "mdi:campfire" => Rez.Drawables.MdiFire,
        "mdi:fire-circle" => Rez.Drawables.MdiFire,
        "mdi:snowflake" => Rez.Drawables.MdiSnowflake,
        "mdi:snowflake-variant" => Rez.Drawables.MdiSnowflake,
        "mdi:air-conditioner" => Rez.Drawables.MdiSnowflake,
        "mdi:air-filter" => Rez.Drawables.MdiSnowflake,
        "mdi:leaf" => Rez.Drawables.MdiLeaf,
        "mdi:sprout" => Rez.Drawables.MdiLeaf,
        "mdi:sprout-outline" => Rez.Drawables.MdiLeaf,
        "mdi:flower" => Rez.Drawables.MdiLeaf,
        "mdi:tree" => Rez.Drawables.MdiLeaf,
        "mdi:grass" => Rez.Drawables.MdiLeaf,
        "mdi:battery" => Rez.Drawables.MdiBattery,
        "mdi:battery-charging" => Rez.Drawables.MdiBattery,
        "mdi:battery-high" => Rez.Drawables.MdiBattery,
        "mdi:battery-medium" => Rez.Drawables.MdiBattery,
        "mdi:silverware-fork-knife" => Rez.Drawables.MdiFood,
        "mdi:silverware" => Rez.Drawables.MdiFood,
        "mdi:silverware-variant" => Rez.Drawables.MdiFood,
        "mdi:food" => Rez.Drawables.MdiFood,
        "mdi:food-fork-drink" => Rez.Drawables.MdiFood,
        "mdi:sofa" => Rez.Drawables.MdiSofa,
        "mdi:sofa-outline" => Rez.Drawables.MdiSofa,
        "mdi:sofa-single" => Rez.Drawables.MdiSofa,
        "mdi:desk-lamp" => Rez.Drawables.MdiDeskLamp,
        "mdi:desk-lamp-on" => Rez.Drawables.MdiDeskLamp,
        "mdi:floor-lamp" => Rez.Drawables.MdiDeskLamp,
        "mdi:kettle" => Rez.Drawables.MdiKettle,
        "mdi:kettle-steam" => Rez.Drawables.MdiKettle,
        "mdi:kettle-outline" => Rez.Drawables.MdiKettle,
        "mdi:water" => Rez.Drawables.MdiWater,
        "mdi:water-outline" => Rez.Drawables.MdiWater,
        "mdi:water-pump" => Rez.Drawables.MdiWater,
        "mdi:sprinkler" => Rez.Drawables.MdiWater,
        "mdi:sprinkler-variant" => Rez.Drawables.MdiWater,
        "mdi:pipe" => Rez.Drawables.MdiWater,
        "mdi:format-list-bulleted" => Rez.Drawables.MdiFormatListBulleted,
        "mdi:format-list-bulleted-square" => Rez.Drawables.MdiFormatListBulleted,
        "mdi:format-list-bulleted-type" => Rez.Drawables.MdiFormatListBulleted,
        "mdi:numeric" => Rez.Drawables.MdiNumeric,
        "mdi:counter" => Rez.Drawables.MdiNumeric,
        "mdi:calendar" => Rez.Drawables.MdiCalendar,
        "mdi:calendar-outline" => Rez.Drawables.MdiCalendar,
        "mdi:clock-outline" => Rez.Drawables.MdiClockOutline,
        "mdi:clock" => Rez.Drawables.MdiClockOutline,
        "mdi:calendar-clock" => Rez.Drawables.MdiCalendarClock,
        "mdi:folder" => Rez.Drawables.MdiFolder,
      };
    }
    return _mdiMap;
  }

  // Maps a Home Assistant `device_class` to a bundled drawable. Used as a
  // fallback icon when an entity has no custom `icon` attribute — Home
  // Assistant derives these icons from the device class in its own UI but does
  // not send them in the `icon` attribute. Only device classes with a matching
  // bundled glyph are listed; extend alongside getMdiMap().
  (:fullmem)
  var _deviceClassMap = null;

  (:fullmem)
  function getDeviceClassMap() {
    if (_deviceClassMap == null) {
      _deviceClassMap = {
        // sensor / binary_sensor device classes
        "battery"          => Rez.Drawables.MdiBattery,
        "battery_charging" => Rez.Drawables.MdiBattery,
        "temperature"      => Rez.Drawables.Temperature,
        "humidity"         => Rez.Drawables.Humidity,
        "carbon_dioxide"   => Rez.Drawables.CO2,
        "pm25"             => Rez.Drawables.AirPM,
        "pm10"             => Rez.Drawables.AirPM,
        "energy"           => Rez.Drawables.EnergyMeter,
        "power"            => Rez.Drawables.MdiPowerPlug,
        "water"            => Rez.Drawables.WaterMeter,
        "gas"              => Rez.Drawables.GasMeter,
        "illuminance"      => Rez.Drawables.MdiWeatherSunny,
        "motion"           => Rez.Drawables.MdiPlay,
        "door"             => Rez.Drawables.MdiDoor,
        "window"           => Rez.Drawables.MdiWindow,
        "garage_door"      => Rez.Drawables.MdiGarage,
        "lock"             => Rez.Drawables.MdiKey,
        "smoke"            => Rez.Drawables.MdiFire,
        "heat"             => Rez.Drawables.MdiFire,
        "moisture"         => Rez.Drawables.MdiWater,
        "plug"             => Rez.Drawables.MdiPowerPlug,
        "outlet"           => Rez.Drawables.MdiPowerPlug,
        "light"            => Rez.Drawables.MdiLightbulb,
        "tv"               => Rez.Drawables.MdiTelevision,
        "speaker"          => Rez.Drawables.MdiSpeaker,
        "vacuum"           => Rez.Drawables.MdiVacuum,
      };
    }
    return _deviceClassMap;
  }

  // Resolves an entity's icon to a drawable. Priority:
  //   1. the explicit Home Assistant `icon` attribute (mdi:*), then
  //   2. the entity's `device_class` (the icon HA's own UI would show), then
  //   3. null — callers fall back to the type/state icon.
  (:fullmem)
  function getMdiIconDrawable(entity) {
    var icon = entity.getIcon();

    if (icon != null) {
      var mdiId = getMdiMap().get(icon);
      if (mdiId != null) {
        return WatchUi.loadResource(mdiId);
      }
    }

    // No custom icon (or it isn't bundled): fall back to the device class.
    var deviceClass = entity.getDeviceClass();
    if (deviceClass != null) {
      var dcId = getDeviceClassMap().get(deviceClass);
      if (dcId != null) {
        return WatchUi.loadResource(dcId);
      }
    }

    return null;
  }

  // Lean build (64 KB widget devices): no bundled mdi:*/device_class glyphs,
  // so every entity falls straight through to its type/state icon.
  (:lowmem)
  function getMdiIconDrawable(entity) {
    return null;
  }

  // Returns the tint color for an entity's state icon, or null when the state
  // has no state-specific tint (sensors, scene/script/button triggers and
  // transitional states keep their current rendering).
  //
  // Two palettes are used depending on the "coloredIcons" setting:
  //  - colored (true):  Home Assistant style colors.
  //  - mono    (false): white brightness only, for monochrome/limited displays.
  //
  // State mapping:
  //   on/open      -> on-highlight  (#FFC010 / 100% white)
  //   off/closed   -> off-dim       (#46729D / 50% white)
  //   unlocked     -> alert red     (#F44539 / 50% white)
  //   locked       -> secure green  (#4DAD51 / 100% white)
  //
  // The color is applied at draw time via Dc.drawBitmap2(:tintColor), so the
  // cached drawables do not need to change.
  function getIconTintColor(entity) {
    var state = entity.getState();

    // Never null: getProperty() falls back to the default.
    var colored = getProperty("coloredIcons", false);

    if (state == Hass.STATE_LOCKED) {
      return colored ? 0x4DAD51 : 0xFFFFFF; // secure: green / full white
    }
    if (state == Hass.STATE_UNLOCKED) {
      return colored ? 0xF44539 : 0x808080; // alert: red / 50% white
    }
    if (state == Hass.STATE_ON || state == Hass.STATE_OPEN) {
      return colored ? 0xFFC010 : 0xFFFFFF; // on-highlight
    }
    if (state == Hass.STATE_OFF || state == Hass.STATE_CLOSED) {
      return colored ? 0x46729D : 0x808080; // off-dim
    }

    return null;
  }

  // True when the device exposes Dc.drawBitmap2() (needed for :tintColor).
  // Some devices - e.g. Instinct 3 Solar (MIP) - do not implement it at all;
  // calling it there throws a "Symbol Not Found Error" at runtime, which
  // cannot be caught reliably because the symbol lookup fails before the
  // method executes.
  //
  // The check is done on the Dc instance (`dc has :drawBitmap2`) instead of
  // `Graphics.Dc has :drawBitmap2`, because resolving the bare `Graphics`
  // module symbol itself throws "Symbol Not Found Error" on those devices.
  var _hasDrawBitmap2 = null;

  function supportsDrawBitmap2(dc) {
    if (_hasDrawBitmap2 == null) {
      _hasDrawBitmap2 = dc has :drawBitmap2;
    }
    return _hasDrawBitmap2;
  }

  // Draws an entity icon, tinting it to `tintColor` when one is given.
  // Dc.drawBitmap2()'s :tintColor option requires the source bitmap to be in
  // native color format; drawables.xml sets automaticPalette="false" on
  // tinted icons to guarantee that, but the try/catch here is a safety net
  // so a misconfigured or future icon degrades to an untinted draw instead
  // of crashing the app (this previously threw an unhandled "Source must be
  // native color format" exception on some color devices).
  //
  // On devices without Dc.drawBitmap2 (e.g. Instinct 3 Solar) the icon is
  // drawn untinted.
  function drawIcon(dc, x, y, drawable, tintColor) {
    if (tintColor != null && supportsDrawBitmap2(dc)) {
      try {
        dc.drawBitmap2(x, y, drawable, {:tintColor => tintColor});
        return;
      } catch (ex) {
        // Fall through to an untinted draw below.
      }
    }
    dc.drawBitmap(x, y, drawable);
  }

  // drawIcon(), the icon scaled by `transform` (a Graphics.AffineTransform),
  // or as drawIcon() draws it when `transform` is null. A transform needs
  // Dc.drawBitmap2 (supportsDrawBitmap2()); AffineTransform (API level
  // 4.2.0) and the bilinear filter (4.2.1) are there wherever drawBitmap2
  // (4.2.1) is. Used by the list view to draw the large icons at 60 px
  // (EntityListView.drawListRow()).
  //
  // Should the scaled draw throw, the icon is drawn as drawIcon() draws it
  // without a tint: at its own size, by Dc.drawBitmap(). Not a second
  // drawBitmap2: the large icons are all in native format, so the tint is
  // not what failed, and the same call would only throw again - uncaught,
  // at every redraw of the list.
  (:fullmem)
  function drawIconScaled(dc, x, y, drawable, tintColor, transform) {
    if (transform == null) {
      drawIcon(dc, x, y, drawable, tintColor);
      return;
    }
    // 1 is Graphics.FILTER_MODE_BILINEAR, which the compiler does not fold:
    // looked up at run time, the name costs 8 bytes of code.
    var options = {:transform => transform, :filterMode => 1};
    try {
      if (tintColor != null) {
        options[:tintColor] = tintColor;
      }
      dc.drawBitmap2(x, y, drawable, options);
    } catch (ex) {
      drawIcon(dc, x, y, drawable, null);
    }
  }

  // What one entity icon takes once it is loaded, in bytes of heap - see
  // measureIconCost(). 0 until measured.
  var iconCost = 0;

  // The entity icons are 60x60 pixels (68 to 103 on the screens of 320 px
  // and more, see resources-hires in monkey.jungle), and what one takes in
  // memory is up to the display: about 1 kB on an Instinct (4 colours),
  // 3.7 kB on a watch with 8 bits per pixel, 7.3 kB in native 16-bit colour,
  // 14 kB at 83 px on a Venu, 32 kB at 103 px with an alpha channel on a
  // Montana 7xx - and a few hundred bytes on Connect IQ 4+,
  // which keeps bitmaps in the graphics pool rather than the heap. The card
  // view loads one for every redraw, in one piece - and an Out Of Memory
  // error cannot be caught. So the cost is measured once at launch, before
  // the entity list is loaded and while the heap is at its emptiest, and
  // EntityCardView.drawIcon() goes without an icon when one no longer fits.
  function measureIconCost() {
    var before = freeMemory();
    var icon = WatchUi.loadResource(Rez.Drawables.Unknown);

    iconCost = before - freeMemory();

    // Used after the measurement, so that it is still loaded during it.
    return icon.getWidth();
  }

  // Bytes of heap still available. The Connect IQ VM collects garbage when an
  // allocation cannot be satisfied, so this is a floor, not an exact figure -
  // but it is the only runtime signal there is, and it is what the low-memory
  // guards in Hass use to stop allocating before the VM throws.
  function freeMemory() {
    return System.getSystemStats().freeMemory;
  }

  // Prints the app's heap usage. Debug builds only - the :debug/:release pair
  // is stripped automatically, so call sites cost nothing in a release build.
  // The budget shown by `monkeyc --build-stats` is code+data; whatever is left
  // of the device's app-type memory limit is what these numbers move within.
  //
  // `tag` must stay a plain literal and any varying part must be passed as
  // `value`: arguments are evaluated at the call site, so building the label
  // with `+` there would allocate a String in release builds too - exactly the
  // kind of allocation this is here to find.
  //
  // For the same reason an argument must never contain a call. The compiler
  // drops a call to the empty release variant only when its arguments are
  // literals, variables or lookups; `list.size()` kept eight call sites in
  // the 64 KB release build, code and label strings included. So pass the
  // thing itself: an Array or Dictionary is logged as its size.
  (:debug)
  function logMem(tag, value) {
    if (value instanceof Lang.Array || value instanceof Lang.Dictionary) {
      value = value.size();
    }
    var s = System.getSystemStats();
    var label = value == null ? tag : tag + "=" + value;
    System.println("MEM " + label + " used=" + s.usedMemory + " free=" + s.freeMemory + " total=" + s.totalMemory);
  }

  // Same :debug/:release stripping as logMem, for plain trace messages.
  // One-, two- or three-part callers all go through this: pass null for
  // unused trailing parts. Concatenation happens inside this function so
  // it only runs in debug builds; passing pre-concatenated text at the
  // call site would defeat the stripping. As with logMem, no argument may
  // contain a call: pass the thing itself. In `b`, an Array is logged as
  // its size and an exception as its message.
  (:debug)
  function debugLog(a, b, c) {
    if (b instanceof Lang.Array) {
      b = b.size();
    } else if (b instanceof Lang.Exception) {
      b = b.getErrorMessage();
    }
    var msg = a;
    if (b != null) {
      msg = msg + b;
    }
    if (c != null) {
      msg = msg + c;
    }
    System.println(msg);
  }

  (:release)
  function debugLog(a, b, c) {
  }

  // For the "<label>: <url>, <params>" web-request trace lines.
  (:debug)
  function debugLogRequest(label, url, params) {
    System.println(label + ": " + url + ", " + params);
  }

  (:release)
  function debugLogRequest(label, url, params) {
  }

  // For "<label><error>" traces - err.toShortString() must stay inside the
  // debug-only body, or the call would run in release builds too.
  (:debug)
  function debugLogError(label, err) {
    System.println(label + err.toShortString());
  }

  (:release)
  function debugLogError(label, err) {
  }

  (:release)
  function logMem(tag, value) {
  }

  (:glance)
  function isRectangularScreen() {
    var deviceSettings = System.getDeviceSettings();
    if (deviceSettings has :screenShape) {
      return deviceSettings.screenShape == System.SCREEN_SHAPE_RECTANGLE;
    }
    return false;
  }

  // Home Assistant input_number/number steps are almost always whole numbers
  // or have 1-2 decimal digits (e.g. 1, 0.5, 0.25) - checking against those
  // avoids showing raw binary-float noise (e.g. "45.00000029802322") without
  // needing general-purpose decimal-counting.
  //
  // input_number/number editing is :fullmem-only (see Entity.mc) - 64 KB
  // widget devices show these entities read-only, so both functions below
  // are only reachable through it.
  (:fullmem)
  function decimalPlacesForStep(step) {
    if (step == null) {
      return 0;
    }

    var stepFloat = step.toFloat();
    if (stepFloat == stepFloat.toNumber()) {
      return 0;
    }
    if ((stepFloat * 10).toNumber() / 10.0 == stepFloat) {
      return 1;
    }
    return 2;
  }

  // Formats a numeric entity value (input_number/number) to the decimal
  // precision implied by its step, instead of the raw float representation.
  // A HA state isn't always a number (e.g. "unavailable"/"unknown" during a
  // refresh) - toFloat() returns null for those, which would crash on
  // .format(); fall back to the raw value rather than formatting it.
  (:fullmem)
  function formatNumberForStep(value, step) {
    var num = value.toFloat();

    if (num == null) {
      return value;
    }

    return num.format("%." + decimalPlacesForStep(step) + "f");
  }
}
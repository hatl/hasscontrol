using Toybox.Application as App;
using Toybox.Background;
using Toybox.Communications as Comm;
using Toybox.Lang;
using Toybox.System;
using Toybox.Time;

// The background refresh (setting "backgroundRefresh", in minutes; see
// Hass.backgroundMinutes()). The system runs this delegate in a process of
// its own on a temporal event, also while the widget is closed. It fetches
// the states of the stored entities one by one and leaves them in storage
// under HassControlApp.BG_DATA_KEY, where the next launch applies them to
// the stored list before the first screen is drawn (Hass.applyBackgroundStates()).
// While they are fresh, the launch does without its own refresh
// (Hass.isBackgroundFresh()).
//
// The background process loads only code annotated :background: nothing of
// Hass, Utils or Scheduler is there. So this class reads the settings and
// the stored list itself, and keeps to what it needs - an entity's state
// and unit. Names, icons and options change at a refresh in the widget only.
//
// What it stores, one flat Array:
//   [time, complete, id, state, unit, id, state, unit, ...]
// time: Time.now().value() when the run ended. complete: true when every
// stored entity with a state was fetched (see _wanted()). unit: null when
// the entity has none.
//
// The process has 30 s before the system ends it, and 32 to 64 kB of
// memory on the devices this tier builds for. Requests go through the phone, one at
// a time; MAX_ENTITIES and TIME_BUDGET keep a run well inside both.
//
// It never touches the Wi-Fi/LTE command (WifiLte.mc) and never sends a
// service call: it only reads.
//
// :bgrefresh: not on the 64 KB devices, nor on the three with 128 KB - the
// delegate is part of the image the widget runs from too, and they would
// store about 8 entities fewer for it (see monkey.jungle).
(:background :fullmem :bgrefresh)
class BgRefreshDelegate extends System.ServiceDelegate {
  // The most entities one run fetches. A run that has more stored ends
  // incomplete, and the widget refreshes at launch as before.
  const MAX_ENTITIES = 40;

  // No request is started after this many ms: a slow phone link must not
  // reach the system's 30 s limit, where the process ends without storing.
  const TIME_BUDGET = 20000;

  // Hass.STORAGE_KEY - the Hass module is not loaded in this process.
  const RECORD_KEY = "Hass/entities/v4/";

  hidden var _ids;
  hidden var _out;
  hidden var _next;
  hidden var _start;
  hidden var _complete;
  hidden var _url;
  hidden var _options;

  function initialize() {
    ServiceDelegate.initialize();

    _ids = new [0];
    _out = new [0];
    _next = 0;
    _start = 0;
    _complete = true;
    _url = null;
    _options = null;
  }

  function onTemporalEvent() {
    _start = System.getTimer();
    _complete = _collectIds();

    if (_ids.size() == 0 || !_prepareRequest()) {
      Background.exit(null);
      return;
    }

    _requestNext();
  }

  // The ids of the stored list, in its order, read from the records the
  // widget wrote (Hass.storeEntities(): the slot count first, then that
  // many slots per entity, the id in the first). Returns false when there
  // were more than MAX_ENTITIES to fetch.
  hidden function _collectIds() {
    var n = 0;
    var record = App.Storage.getValue(RECORD_KEY + n);

    while (record instanceof Lang.Array && record.size() > 0) {
      var stride = record[0];

      if (!(stride instanceof Lang.Number) || stride < 1) {
        break;
      }

      for (var i = 1; i < record.size(); i += stride) {
        var id = record[i];

        if (id instanceof Lang.String && _wanted(id)) {
          if (_ids.size() >= MAX_ENTITIES) {
            return false;
          }
          _ids.add(id);
        }
      }

      record = null;
      n++;
      record = App.Storage.getValue(RECORD_KEY + n);
    }

    return true;
  }

  // Scenes, scripts and buttons have no state the widget shows.
  hidden function _wanted(id) {
    return id.find("scene.") != 0
      && id.find("script.") != 0
      && id.find("button.") != 0
      && id.find("input_button.") != 0;
  }

  // The URL and headers the widget's own requests use (Client.mc,
  // OAuthClient.doAuthenticatedWebRequest()). Returns false when no request
  // can be made: no https host, or no usable token. The OAuth access token
  // is used only while it is valid - a refresh of it would store new
  // tokens from here, next to the widget's own login.
  hidden function _prepareRequest() {
    var host = _property("host");

    // https only. The widget also accepts plain http to the loopback host
    // (Client.isLoopbackHttpUrl()); the background refresh does not.
    if (!(host instanceof Lang.String) || host.find("https://") != 0) {
      return false;
    }

    if (host.substring(host.length() - 1, host.length()).equals("/")) {
      host = host.substring(0, host.length() - 1);
    }

    var token = _property("accessToken");

    if (!(token instanceof Lang.String) || token.length() == 0) {
      token = App.Storage.getValue("access_token");

      var expires = App.Storage.getValue("expires");

      // The same minute of margin as OauthCredentials.hasExpired().
      if (
        !(token instanceof Lang.String)
        || !(expires instanceof Lang.Number)
        || expires - Time.now().value() < 60
      ) {
        return false;
      }
    }

    var headers = {
      "Content-Type" => Comm.REQUEST_CONTENT_TYPE_JSON,
      "Authorization" => "Bearer " + token
    };

    var headerKey = _property("additional_header_key");

    if (headerKey instanceof Lang.String && headerKey.length() > 0) {
      var headerValue = _property("additional_header_value");
      headers[headerKey] = headerValue instanceof Lang.String ? headerValue : "";
    }

    _url = host + "/api/states/";
    _options = {
      :method => Comm.HTTP_REQUEST_METHOD_GET,
      :headers => headers,
      :responseType => Comm.HTTP_RESPONSE_CONTENT_TYPE_JSON
    };

    return true;
  }

  // Utils.getProperty() is not loaded here. A key the stored settings do
  // not have throws (see AGENTS.md).
  hidden function _property(key) {
    try {
      return App.Properties.getValue(key);
    } catch (e) {
      return null;
    }
  }

  hidden function _requestNext() {
    if (_next >= _ids.size()) {
      _finish();
      return;
    }

    if (System.getTimer() - _start > TIME_BUDGET) {
      _complete = false;
      _finish();
      return;
    }

    Comm.makeWebRequest(_url + _ids[_next], {}, _options, method(:onResponse));
  }

  function onResponse(responseCode, data) {
    var id = _ids[_next];

    _next++;

    if (responseCode == 200 && data instanceof Lang.Dictionary) {
      var state = data["state"];
      var attributes = data["attributes"];
      var unit = attributes instanceof Lang.Dictionary ? attributes["unit_of_measurement"] : null;

      if (state instanceof Lang.String) {
        _out.add(id);
        _out.add(state);
        _out.add(unit instanceof Lang.String ? unit : null);
      }
    } else if (responseCode != 404) {
      // A 404 is an entity that is gone: there is nothing to learn about
      // it. Anything else leaves its state unknown.
      _complete = false;

      // No phone (negative codes) or no access: every further request would
      // fail the same way.
      if (responseCode < 0 || responseCode == 401 || responseCode == 403) {
        _finish();
        return;
      }
    }

    data = null;
    _requestNext();
  }

  // Stores what was fetched and ends the process. Storage can be written
  // from the background from Connect IQ 3.2 on; before that the data goes
  // to the widget, whose onBackgroundData() stores it.
  hidden function _finish() {
    if (_out.size() == 0) {
      Background.exit(null);
      return;
    }

    var data = [Time.now().value(), _complete];

    data.addAll(_out);
    _out = null;

    try {
      App.Storage.setValue(HassControlApp.BG_DATA_KEY, data);
      data = true;
    } catch (e) {
      // ObjectStoreAccessException: hand the data over instead.
    }

    try {
      Background.exit(data);
    } catch (e) {
      // ExitDataSizeLimitException (about 8 kB): this run is lost, the
      // next one tries again.
      Background.exit(null);
    }
  }
}

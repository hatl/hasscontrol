
using Toybox.Lang;
using Toybox.System;
using Utils;

module Hass {
  class Entity {
    // Persisted form: this many flat slots per entity, laid end to end in
    // the records Hass.storeEntities() writes - see writeToStorage()/
    // createFromStorage(). Entities used to be stored as one seven-key
    // Dictionary each; serialising 13 of those blew past the free-heap floor
    // and crashed inside App.Storage.setValue() on Instinct 2X. A Dictionary
    // carries its hash table and per-entry objects, a flat Array is one
    // allocation of plain slots.
    //
    // `ext` is deliberately not persisted: external (settings-defined)
    // entities are never written, so it is always false on read.
    //
    // select/input_select's `options` (a String Array) and
    // input_number/number's min/max/step are dropped from the persisted
    // form on 64 KB widget devices (:lowmem, see monkey.jungle) entirely -
    // those fields only exist on :fullmem at all (see _mOptions/_mMin/
    // _mMax/_mStep below), since these devices only ever display
    // select/input_select/input_number/number read-only, the same way a
    // plain sensor is displayed, and never need them.
    //
    // A group (TYPE_GROUP, :fullmem) keeps its member ids in the options
    // slot (6), and slot 10 marks an entity that is a member of nested
    // groups only (see isNested()).
    (:fullmem)
    static const STORED_FIELDS = 11;

    (:lowmem)
    static const STORED_FIELDS = 6;

    // What :fullmem wrote from 2.2.0 to 3.1.0: ten slots, all but the
    // nested mark. A record of these is read with all ten (see
    // createFromStorage()), and so is the flat Array of 2.2.0 to 2.3.0 (see
    // Hass._migrateStoredEntities()).
    (:fullmem)
    static const STORED_FIELDS_V3 = 10;

    // The fewest slots a stored entity ever had: what :lowmem writes, and
    // what :fullmem wrote before 2.2.0, when its stride grew to 10 to
    // persist select's options and input_number/number's min/max/step. A
    // stored Array says how many slots its entities have (see
    // Hass.STORAGE_KEY); either tier reads every size - :lowmem the first
    // six slots, :fullmem a six-slot entity through createFromV2Storage().
    static const STORED_FIELDS_MIN = 6;

    // The option and member strings writeToStorage() has put into the record
    // it is filling, see there.
    (:fullmem)
    static var _recordListed = 0;

    // The longest sensor-like value writeToStorage() keeps. Home Assistant
    // allows 255 characters; options, numbers and dates are far shorter,
    // and a long text sensor only shows less until the next refresh.
    (:fullmem)
    static const MAX_STORED_VALUE = 64;

    // Appends this entity at `offset` and returns the next free offset.
    //
    // Slot 2 holds the state word - or, for a value shown like a sensor's
    // (STATE_SENSOR: sensor, select, input_number/number and the date/time
    // entities), the value itself, up to MAX_STORED_VALUE characters, so
    // that it is still there after a launch without the phone (see
    // restoreValue()). Only on :fullmem: the 64 KB tier keeps "unknown"
    // there, as before, to spare its storage budget.
    //
    // A record also ends early once its option and member strings exceed
    // Hass.STORE_MAX_LISTED: then this returns the record's end instead,
    // and Hass.storeEntities() goes on with the next record. The entities of
    // a record are written one after the other, the first at slot 1 - which
    // is where the count starts again.
    (:fullmem)
    function writeToStorage(target, offset) {
      var state = Entity.stateToString(_mState);

      if (_mState == STATE_SENSOR && _mSensorValue != null) {
        state = _mSensorValue.length() > MAX_STORED_VALUE
          ? _mSensorValue.substring(0, MAX_STORED_VALUE)
          : _mSensorValue;
      }

      target[offset]     = _mId;
      target[offset + 1] = _mName;
      target[offset + 2] = state;
      target[offset + 3] = _mSensorClass;
      target[offset + 4] = _mIcon;
      target[offset + 5] = _mDeviceClass;
      target[offset + 6] = _mOptions;
      target[offset + 7] = _mMin;
      target[offset + 8] = _mMax;
      target[offset + 9] = _mStep;
      target[offset + 10] = _mExt == null;

      if (offset == 1) {
        _recordListed = 0;
      }

      if (_mOptions instanceof Lang.Array) {
        _recordListed += _mOptions.size();
      }

      return _recordListed > Hass.STORE_MAX_LISTED ? target.size() : offset + Entity.STORED_FIELDS;
    }

    // Slots 4 and 5 (icon, device class) stay null: this tier has neither
    // (see _mIcon). The slots remain, so both tiers agree on the first six.
    (:lowmem)
    function writeToStorage(target, offset) {
      target[offset]     = _mId;
      target[offset + 1] = _mName;
      target[offset + 2] = Entity.stateToString(_mState);
      target[offset + 3] = _mSensorClass;

      return offset + Entity.STORED_FIELDS;
    }

    // `stride` is the number of slots this entity has in `stored`. Anything
    // but a String as the id - the null of an unused slot, or a damaged
    // record - is no entity. (Lang.String, not String: a bare `String`
    // resolves in an instance method such as setState(), but ends in
    // "Symbol Not Found" in a static function.)
    //
    // Ten slots and more are read in full: a record of 3.x has ten, and
    // sending it the six-slot way would lose every select's options and
    // every number's min/max/step with the update.
    (:fullmem)
    static function createFromStorage(stored, offset, stride) {
      if (stride < STORED_FIELDS_V3) {
        return createFromV2Storage(stored, offset);
      }

      var id = stored[offset];

      if (!(id instanceof Lang.String)) {
        return null;
      }

      var name = stored[offset + 1];

      var entity = new Entity({
        :id => id,
        :name => name instanceof Lang.String ? name : id,
        :state => stored[offset + 2],
        :sensorClass => stored[offset + 3],
        :icon => stored[offset + 4],
        :deviceClass => stored[offset + 5],
        :options => stored[offset + 6],
        :min => stored[offset + 7],
        :max => stored[offset + 8],
        :step => stored[offset + 9]
      });

      entity.restoreValue(stored[offset + 2]);

      // Ten slots have no nested mark: up to 3.1.0 every stored entity was
      // a member of the imported group itself. Nor members: a group with a
      // list in a ten-slot record is one 3.1.0 kept from this version and
      // wrote again without the marks (a downgrade and back). It counts as
      // never imported, so that the launch imports again.
      if (stride < STORED_FIELDS) {
        if (entity.getType() == TYPE_GROUP) {
          entity.setOptions(null);
        }
      } else if (stored[offset + 10] == true) {
        entity.setNested(true);
      }

      return entity;
    }

    // Puts back the value writeToStorage() kept for a sensor-like entity,
    // the way a refresh sets it. Needs the type, so it runs once
    // initialize() has detected that. Decided by the type rather than by
    // the word: a text sensor or an option may well read "on" or "open".
    // "unknown" and "unavailable" mean there is no value - and data stored
    // by earlier versions holds "unknown" for all of these entities. Anything
    // but a String (a damaged or misaligned record) is left alone: it must
    // not stop every launch at loadStoredEntities().
    (:fullmem)
    function restoreValue(value) {
      if (
        value instanceof String
        && (_mType == TYPE_SENSOR || _mType == TYPE_SELECT || _mType == TYPE_INPUT_NUMBER || _mType == TYPE_DATETIME)
        && !HASS_STATE_UNKNOWN.equals(value)
        && !"unavailable".equals(value)
      ) {
        setState(value);
      }
    }

    // The first six slots are the same whatever the stride, and all this
    // tier keeps.
    (:lowmem)
    static function createFromStorage(stored, offset, stride) {
      var id = stored[offset];

      if (!(id instanceof Lang.String)) {
        return null;
      }

      var name = stored[offset + 1];

      return new Entity({
        :id => id,
        :name => name instanceof Lang.String ? name : id,
        :state => stored[offset + 2],
        :sensorClass => stored[offset + 3]
      });
    }

    // Reads a six-slot entity: the pre-2.2.0 flat format (keyed under
    // "Hass/entities/v2"), or a record written by the 64 KB tier. The
    // extended fields (options, min, max, step) don't exist there and are
    // left null here; the next entity refresh repopulates them from the
    // live state via _applyExtendedAttributes().
    (:fullmem)
    static function createFromV2Storage(stored, offset) {
      var id = stored[offset];

      if (!(id instanceof Lang.String)) {
        return null;
      }

      var name = stored[offset + 1];

      return new Entity({
        :id => id,
        :name => name instanceof Lang.String ? name : id,
        :state => stored[offset + 2],
        :sensorClass => stored[offset + 3],
        :icon => stored[offset + 4],
        :deviceClass => stored[offset + 5]
      });
    }

    // Reads the pre-2.0.4 storage format. Only used by the one-time migration
    // in Hass._migrateStoredEntities() - on :fullmem; the 64 KB tier does
    // not read that format any more.
    (:fullmem)
    static function createFromDict(dict) {
      // Null safety: check for null or invalid dictionary
      if (dict == null) {
        Utils.debugLog("Entity.createFromDict: dict is null, skipping", null, null);
        return null;
      }
      if (dict["id"] == null) {
        Utils.debugLog("Entity.createFromDict: dict[id] is null, skipping", null, null);
        return null;
      }
      return new Entity({
        :id => dict["id"],
        :name => dict["name"] != null ? dict["name"] : dict["id"],
        :state => dict["state"],
        :ext => dict["ext"],
        :sensorClass => dict["sensorClass"],
        :icon => dict["icon"],
        :deviceClass => dict["deviceClass"]
      });
    }

    static function stringToState(stateInText) {
      if (stateInText == null) {
        return null;
      }
      if (HASS_STATE_ON.equals(stateInText)) {
        return STATE_ON;
      }
      if (HASS_STATE_OFF.equals(stateInText)) {
        return STATE_OFF;
      }
      if (HASS_STATE_LOCKED.equals(stateInText)) {
        return STATE_LOCKED;
      }
      if (HASS_STATE_UNLOCKED.equals(stateInText)) {
        return STATE_UNLOCKED;
      }
      if (HASS_STATE_LOCKING.equals(stateInText)) {
        return STATE_LOCKING;
      }
      if (HASS_STATE_UNLOCKING.equals(stateInText)) {
        return STATE_UNLOCKING;
      }
      if (HASS_STATE_OPEN.equals(stateInText)) {
        return STATE_OPEN;
      }
      if (HASS_STATE_OPENING.equals(stateInText)) {
        return STATE_OPENING;
      }
      if (HASS_STATE_CLOSED.equals(stateInText)) {
        return STATE_CLOSED;
      }
      if (HASS_STATE_CLOSING.equals(stateInText)) {
        return STATE_CLOSING;
      }

      return STATE_UNKNOWN;
    }

    static function stateToString(state) {
      if (state == STATE_ON) {
        return HASS_STATE_ON;
      }
      if (state == STATE_OFF) {
        return HASS_STATE_OFF;
      }
      if (state == STATE_OPEN) {
        return HASS_STATE_OPEN;
      }
      if (state == STATE_OPENING) {
        return HASS_STATE_OPENING;
      }
      if (state == STATE_CLOSED) {
        return HASS_STATE_CLOSED;
      }
      if (state == STATE_CLOSING) {
        return HASS_STATE_CLOSING;
      }
      if (state == STATE_LOCKED) {
        return HASS_STATE_LOCKED;
      }
      if (state == STATE_UNLOCKED) {
        return HASS_STATE_UNLOCKED;
      }
      if (state == STATE_LOCKING) {
        return HASS_STATE_LOCKING;
      }
      if (state == STATE_UNLOCKING) {
        return HASS_STATE_UNLOCKING;
      }

      if (state == null) {
        return null;
      }

      return HASS_STATE_UNKNOWN;
    }

    hidden var _mId; // Home assistant id
    hidden var _mType; // Type of entity
    hidden var _mName; // Name
    hidden var _mState; // Current State
    // Is this entity loaded from settings? On :fullmem also the nested mark
    // (see isNested()): true - from the "scenes" setting, false - imported,
    // at the root, null - imported, a member of nested groups only. One
    // member for both, as the two exclude each other (an external entity is
    // always at the root): a member of its own cost 12 bytes in every
    // entity.
    hidden var _mExt;
    hidden var _mSensorValue; // Custom state info text
    hidden var _mSensorClass; // Device class for sensor

    // The Home Assistant `icon` attribute (e.g. "mdi:movie-open") and
    // `device_class` attribute (e.g. "battery"), for the icon tables of
    // Utils.getMdiIconDrawable(). The 64 KB tier has no such tables, never
    // set either one (Hass._applyIconAttributes()) - and still carried both
    // members, 12 bytes each in every entity, along with whatever string an
    // earlier release had stored there. Neither exists on that tier now.
    (:fullmem)
    hidden var _mIcon;
    (:fullmem)
    hidden var _mDeviceClass;

    // select/input_select's `options` and input_number/number's
    // min/max/step/service domain - editing-only data, needed for the
    // Menu2 option picker and InputNumberEditView screen, both
    // (:fullmem)-only (see monkey.jungle). 64 KB widget devices display
    // these entities read-only, so none of this exists there. The date/time
    // entities (DateTimeEditView) only need the service domain.
    //
    // _mOptions also holds a group's member ids (see getMembers()): a group
    // has no options and a select no members, and a member of its own would
    // cost 12 bytes in every entity.
    (:fullmem)
    hidden var _mOptions;
    (:fullmem)
    hidden var _mMin;
    (:fullmem)
    hidden var _mMax;
    (:fullmem)
    hidden var _mStep;
    (:fullmem)
    hidden var _mServiceDomain;

    // getDisplayValue()'s last text for a date/time entity, and the state
    // string it was made from. Not persisted.
    (:fullmem)
    hidden var _mDisplayText;
    (:fullmem)
    hidden var _mDisplayFrom;

    function initialize(entity) {
      _mId = entity[:id];
      _mName = entity[:name];
      _mState = Entity.stringToState(entity[:state]);
      _mExt = entity[:ext] == true;
      _mSensorClass = entity[:sensorClass];
      _initExtendedFields(entity);

      // Null safety: prevent crash if _mId is null
      if (_mId == null) {
        Utils.debugLog("Entity.initialize: entity ID is null", null, null);
        _mType = TYPE_UNKNOWN;
        return;
      }

      if (_mId.find("scene.") != null) {
        _mType = TYPE_SCENE;
      } else if (_mId.find("light.") != null) {
        _mType = TYPE_LIGHT;
      } else if (_mId.find("switch.") != null) {
        _mType = TYPE_SWITCH;
      } else if (_mId.find("valve.") != null) {
        _mType = TYPE_VALVE;
      } else if (_mId.find("automation.") != null) {
        _mType = TYPE_AUTOMATION;
      } else if (_mId.find("script.") != null) {
        _mType = TYPE_SCRIPT;
      } else if (_mId.find("lock.") != null) {
        _mType = TYPE_LOCK;
      } else if (_mId.find("cover.") != null) {
        _mType = TYPE_COVER;
      } else if (_mId.find("fan.") != null) {
        _mType = TYPE_FAN;
      } else if (_mId.find("binary_sensor.") != null) {
        _mType = TYPE_BINARY_SENSOR;
      } else if (_mId.find("input_boolean.") != null) {
        _mType = TYPE_INPUT_BOOLEAN;
      } else if (_mId.find("input_button.") != null) {
        _mType = TYPE_INPUT_BUTTON;
      } else if (_mId.find("button.") != null) {
        _mType = TYPE_BUTTON;
      } else if (_mId.find("sensor.") != null) {
        _mType = TYPE_SENSOR;
      } else {
        _mType = detectExtendedType(_mId);
      }
    }

    // select/input_select/input_number/number are recognized on every
    // tier (needed so setState() below displays their current value like
    // a plain sensor everywhere - see STATE_SENSOR), but only :fullmem
    // devices can edit them (Menu2 option picker, InputNumberEditView
    // screen) - 64 KB widget devices (:lowmem, see monkey.jungle) show
    // them read-only. _mServiceDomain only exists on :fullmem (only the
    // editing call sites need to know which HA domain to call), so this
    // is split into two variants purely to keep that assignment out of
    // the :lowmem build.
    //
    // "select."/"number." alone are enough to catch both a domain and its
    // input_ variant, since each is a substring of the other (e.g.
    // "select." matches inside "input_select."), so there's no need to
    // check the two separately. The actual domain for the service call
    // (needed because HA accepts a select_option/set_value call for the
    // wrong domain with a 200 but silently ignores it) just depends on
    // whether the id itself starts with "input_" - a fixed-literal check
    // rather than slicing a new String out of id.
    //
    // input_datetime/date/time/datetime (TYPE_DATETIME) work the same way:
    // read-only on the 64 KB tier, edited in DateTimeEditView on :fullmem.
    // Their checks are prefix tests (== 0), not substring ones: "time."
    // occurs inside "input_datetime." and "datetime.", and "date." inside
    // "update." (a domain of its own) - with input_datetime checked first.
    // Whether one has a date, a time or both is derived when needed, never
    // stored (DateTimeValue.modeOf()).
    (:fullmem)
    hidden function detectExtendedType(id) {
      if (id.find("select.") != null) {
        _mServiceDomain = id.find("input_") == 0 ? "input_select" : "select";
        return TYPE_SELECT;
      }
      if (id.find("number.") != null) {
        _mServiceDomain = id.find("input_") == 0 ? "input_number" : "number";
        return TYPE_INPUT_NUMBER;
      }
      if (id.find("input_datetime.") == 0) {
        _mServiceDomain = "input_datetime";
        return TYPE_DATETIME;
      }
      if (id.find("datetime.") == 0) {
        _mServiceDomain = "datetime";
        return TYPE_DATETIME;
      }
      if (id.find("date.") == 0) {
        _mServiceDomain = "date";
        return TYPE_DATETIME;
      }
      if (id.find("time.") == 0) {
        _mServiceDomain = "time";
        return TYPE_DATETIME;
      }
      // An old-style group, followed by the import (Hass.importEntities()).
      // None of the substring tests before this one matches "group.": no
      // domain they look for ends in "group". On the 64 KB tier such a
      // member is not imported at all.
      if (id.find("group.") == 0) {
        return TYPE_GROUP;
      }
      return TYPE_UNKNOWN;
    }

    (:lowmem)
    hidden function detectExtendedType(id) {
      if (id.find("select.") != null) {
        return TYPE_SELECT;
      }
      if (id.find("number.") != null) {
        return TYPE_INPUT_NUMBER;
      }
      if (
        id.find("input_datetime.") == 0
        || id.find("datetime.") == 0
        || id.find("date.") == 0
        || id.find("time.") == 0
      ) {
        return TYPE_DATETIME;
      }
      return TYPE_UNKNOWN;
    }

    (:fullmem)
    hidden function _initExtendedFields(entity) {
      _mIcon = entity[:icon];
      _mDeviceClass = entity[:deviceClass];
      _mOptions = entity[:options];
      _mMin = entity[:min];
      _mMax = entity[:max];
      _mStep = entity[:step];
      _mDisplayText = null;
      _mDisplayFrom = null;
    }

    (:lowmem)
    hidden function _initExtendedFields(entity) {
    }

    function getId() {
      return _mId;
    }

    function getName() {
      if (_mState == STATE_SENSOR) {
        return _mName + "\n" + getDisplayValue();
      }
      else {
        return _mName;
      }
    }

    // An equal name keeps the String that is there. Every refresh brings
    // every name again, as a new String - and replacing one String by an
    // equal one frees a small block here and keeps a small block there.
    // After a refresh of the whole list the free heap was in pieces, and
    // whatever needs a few kB in one piece (an icon, a stored record) ran
    // out of memory with plenty still free. The same goes for a sensor's
    // value in setState().
    function setName(newName) {
      if (newName == null || !newName.equals(_mName)) {
        _mName = newName;
      }
    }

    function getRawName() {
      return _mName;
    }

    function getType() {
      return _mType;
    }

    function setState(newState) {
      if (newState instanceof String) {
        if (_mType == TYPE_SENSOR || _mType == TYPE_SELECT || _mType == TYPE_INPUT_NUMBER || _mType == TYPE_DATETIME) {
          _mState = STATE_SENSOR;
          if (!newState.equals(_mSensorValue)) {
            _mSensorValue = newState;
          }
        } else {
          _mState = Entity.stringToState(newState);
        }
        return;
      }

      if (
        newState != null
        && newState != STATE_ON
        && newState != STATE_OFF
        && newState != STATE_LOCKED
        && newState != STATE_UNLOCKED
        && newState != STATE_LOCKING
        && newState != STATE_UNLOCKING
        && newState != STATE_CLOSED
        && newState != STATE_CLOSING
        && newState != STATE_OPEN
        && newState != STATE_OPENING
        && newState != STATE_SENSOR
        && newState != STATE_UNKNOWN
      ) {
        throw new Toybox.Lang.InvalidValueException("Invalid entity state value");
      }

      _mState = newState;
    }

    function getState() {
      return _mState;
    }


    function getSensorValue() {
      return _mSensorValue;
    }

    // The sensor value as the list and the card show it. A date/time
    // entity's state becomes text for people: "2026-11-01", "14:30" (or
    // "2:30 PM" on a 12-hour watch) or "2026-11-01 14:30", datetime.* in the
    // watch's local time - see DateTimeValue.displayText(). Any other value
    // is shown unchanged.
    //
    // getName() asks for this twice per visible row on every redraw, and the
    // text takes parsing the state and reading the device settings - so it
    // is only made again when the state string has changed. A new time zone
    // or 12/24-hour setting therefore shows with the next state.
    (:fullmem)
    function getDisplayValue() {
      if (_mType == TYPE_DATETIME && _mSensorValue != null) {
        if (_mDisplayFrom == null || !_mDisplayFrom.equals(_mSensorValue)) {
          _mDisplayText = DateTimeValue.displayText(self);
          _mDisplayFrom = _mSensorValue;
        }
        return _mDisplayText;
      }
      return _mSensorValue;
    }

    // The 64 KB tier keeps it small: a date/time entity's state with the
    // seconds (and with them any "+00:00") dropped and the "T" replaced by
    // a space - "2026-11-01T13:30:00+00:00" -> "2026-11-01 13:30",
    // "2026-12-24 18:00:00" -> "2026-12-24 18:00", "06:30:00" -> "06:30".
    // No time zone conversion, so datetime.* entities show in UTC there,
    // and no 12-hour clock. A state without a time ("2026-07-01",
    // "unknown") is shown as it is.
    (:lowmem)
    function getDisplayValue() {
      var text = _mSensorValue;

      if (_mType == TYPE_DATETIME && text != null) {
        var colon = text.find(":");

        if (colon != null && text.length() >= colon + 3) {
          // A date comes first where the time's colon is past it.
          text = colon > 10
            ? text.substring(0, 10) + " " + text.substring(11, colon + 3)
            : text.substring(0, colon + 3);
        }
      }

      return text;
    }

    function getSensorClass() {
      return _mSensorClass;
    }

    function setSensorClass(newSensorClass) {
      _mSensorClass = newSensorClass;
    }

    // Home Assistant `icon` attribute (e.g. "mdi:movie-open"), or null when unset.
    (:fullmem)
    function getIcon() {
      return _mIcon;
    }

    (:fullmem)
    function setIcon(newIcon) {
      _mIcon = newIcon;
    }

    // Home Assistant `device_class` attribute (e.g. "battery"), or null when unset.
    (:fullmem)
    function getDeviceClass() {
      return _mDeviceClass;
    }

    (:fullmem)
    function setDeviceClass(newDeviceClass) {
      _mDeviceClass = newDeviceClass;
    }

    (:fullmem)
    function getOptions() {
      return _mOptions;
    }

    (:fullmem)
    function setOptions(newOptions) {
      _mOptions = newOptions;
    }

    (:fullmem)
    function getMin() {
      return _mMin;
    }

    (:fullmem)
    function setMin(newMin) {
      _mMin = newMin;
    }

    (:fullmem)
    function getMax() {
      return _mMax;
    }

    (:fullmem)
    function setMax(newMax) {
      _mMax = newMax;
    }

    (:fullmem)
    function getStep() {
      return _mStep;
    }

    (:fullmem)
    function setStep(newStep) {
      _mStep = newStep;
    }

    (:fullmem)
    function getServiceDomain() {
      return _mServiceDomain;
    }

    // A group's members: the ids of its member entities in Home
    // Assistant's order, each the member entity's own id String (see
    // Hass.getGroupMembers(), which resolves them for the views). An empty
    // Array for a group without members; null for a group that was never
    // imported (stored by 3.1.0 or earlier, see Hass.needsImport()) and for
    // every other type. Set through setOptions() (see _mOptions).
    (:fullmem)
    function getMembers() {
      return _mType == TYPE_GROUP ? _mOptions : null;
    }

    // True for an entity that is a member of nested groups only, not of
    // the imported group itself: a root view that lists groups leaves it
    // out (see Hass.getEntitiesByTypes()), it shows inside its groups. Kept
    // in _mExt.
    (:fullmem)
    function isNested() {
      return _mExt == null;
    }

    // For an imported entity: also takes an external one over (see
    // Hass._commitImport()).
    (:fullmem)
    function setNested(nested) {
      _mExt = nested ? null : false;
    }

    (:fullmem)
    function isExternal() {
      return _mExt == true;
    }

    (:lowmem)
    function isExternal() {
      return _mExt;
    }

    function isTransitional() {
      return _mState == STATE_CLOSING || _mState == STATE_OPENING || _mState == STATE_LOCKING || _mState == STATE_UNLOCKING;
    }

    // On :fullmem the import takes an external entity over with
    // setNested().
    (:lowmem)
    function setExternal(isExternal) {
      _mExt = isExternal;
    }
  }
}

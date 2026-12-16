using Toybox.Application as App;
using Toybox.Communications as Comm;
using Toybox.WatchUi as Ui;
using Toybox.System;
using Toybox.Lang;
using Toybox.Time;
using Toybox.Background;

using Utils;

module Hass {
  // The entity list is stored as records of up to STORE_CHUNK entities
  // each (fewer where they list many options or members, see
  // STORE_MAX_LISTED), under STORAGE_KEY + "0", "1", ... - the list ends at
  // the first missing record. A record is a flat Array: the number of slots
  // per entity first (Entity.STORED_FIELDS of the build that wrote it), then
  // that many slots for every entity (see Entity.writeToStorage()), null
  // where unused.
  //
  // Why records: Application.Storage serialises a value inside the app's
  // heap, and an Out Of Memory error cannot be caught. Written as one Array
  // (up to 2.3.0), a list of 20 to 26 entities needed about 6 kB of free
  // heap on an Instinct 2X, and every refresh - that is every launch - ended
  // in a crash. One record needs a small, fixed amount whatever the size of
  // the list (see STORE_MIN_FREE). It also keeps a long list clear of
  // Storage's limit of 32 kB per value.
  //
  // Why the slot count is in the record: the two build tiers store a
  // different number of slots. Reading it from the record lets either tier
  // load what the other wrote, should a device ever move between them.
  const STORAGE_KEY = "Hass/entities/v4/";

  // What earlier releases wrote, read once by _migrateStoredEntities(): one
  // flat Array for the whole list, and before that one Dictionary per entity
  // under the legacy key.
  //   v2: 6 slots per entity - every device in 2.1.0, :lowmem again from
  //       2.2.1 to 2.3.0
  //   v3: 10 slots per entity on :fullmem, 2.2.0 to 2.3.0 - and 6 slots on
  //       :lowmem in 2.2.0 alone, which used this key on both tiers. 2.2.1
  //       went back to v2 there and left the v3 list where it was.
  const STORAGE_KEY_V3 = "Hass/entities/v3";

  const STORAGE_KEY_V2 = "Hass/entities/v2";

  (:fullmem)
  const STORAGE_KEY_LEGACY = "Hass/entities";

  // Entities per record, and the free heap storeEntities() asks for before
  // it writes. Measured in the simulator (Instinct 2X; the heap filled until
  // a given amount was free, then one record built and written): a record
  // needs free heap in proportion to its entities and their strings, with
  // next to no fixed part -
  //    6 slots per entity: 0.3 kB for 1 entity, 1.3 kB for 4, 1.8 kB for 6,
  //      3.0 kB for 12, 5.7 kB for 24; 2.6 kB for 6 whose ids have 53 and
  //      whose names have 39 characters
  //   10 slots per entity: 3.3 kB for 12, 6.4 kB for 24; 6.3 kB for 8
  //      selects with 20 options each
  // Reading a record back takes about nine tenths of what writing it does.
  //
  // The floors leave room for a record of long names (:lowmem) or of
  // nothing but large selects (:fullmem). On :lowmem the floor stays below
  // MIN_FREE_MEMORY, so a list that could be refreshed can be stored. On
  // :fullmem only the three 128 KB devices ever get near theirs.
  (:lowmem)
  const STORE_CHUNK = 4;

  (:fullmem)
  const STORE_CHUNK = 8;

  (:lowmem)
  const STORE_MIN_FREE = 3000;

  (:fullmem)
  const STORE_MIN_FREE = 10000;

  // A record also ends once the option and member strings in it - a
  // select's options, a group's member ids - exceed this many (see
  // Entity.writeToStorage()): they are what makes a record of eight
  // entities need more than STORE_MIN_FREE. Measured on a Forerunner 255
  // (the heap filled until a given amount was free, then one record of
  // eight entities written over one like it, as every store after the
  // first does): 2.0 to 2.5 kB plus about 25 bytes per string, whatever its
  // length and whether other lists hold the same String - 5.0 to 5.5 kB for
  // eight groups of 15 member ids, 8.0 to 8.5 kB for eight groups of 30, 11
  // to 12 kB for eight groups of 45 (the same on an Instinct E), 5.5 to 6.0
  // kB for eight selects with 20 options each. At 100 strings a record
  // stays below 5 kB, plus what the entity that crosses the line lists
  // itself. Without this, eight groups that list the same 45 lights ended a
  // store on an Instinct E 45mm in Out Of Memory with 10.1 and 10.2 kB free.
  (:fullmem)
  const STORE_MAX_LISTED = 100;

  var client = null;
  var _entities = new [0];
  var _entitiesToRefresh = new [0];
  var _transitionalEntities =  new [0];
  var _continueRefreshOnError = false;
  var _refreshActive = false;

  // The time of the background refresh's data applied last, in
  // Time.now().value() seconds, and whether that run covered the whole
  // list. null: none applied. See applyBackgroundStates() and
  // isBackgroundFresh(). :fullmem only.
  (:fullmem :bgrefresh)
  var _bgTime = null;
  (:fullmem :bgrefresh)
  var _bgComplete = false;

  // Slack on the freshness of background data (see isBackgroundFresh()): a
  // temporal event runs a little late, and a run takes up to half a minute.
  (:fullmem :bgrefresh)
  const BG_SLACK = 60;

  // The member ids of the imported group, from its response until the
  // deferred job builds the list (see _onReceiveEntities()). :lowmem: the
  // full-memory import follows nested groups (see importEntities()).
  (:lowmem)
  var _pendingImportIds = null;

  // The ids of _entities, index for index, for a native lookup by id (see
  // getEntity()) - the entities' own id Strings, 5 bytes each. Kept by
  // loadStoredEntities() and the import; the external entities that
  // loadScenesFromSettings() appends at the end are not in it.
  (:fullmem)
  var _ids = new [0];

  // The member ids of the groups loadStoredEntities() has read so far, each
  // once (see _shareIds()); null outside of it.
  (:fullmem)
  var _loadIds = null;

  // Not null while a long list loads in steps (see _loadStep()); true once
  // App.runStartupWork() waits for the last one. Never on the 64 KB tier:
  // as a constant there, the checks of it in code both tiers share are
  // left out of its build.
  (:fullmem)
  var _loadNext = null;
  (:lowmem)
  const _loadNext = null;

  // Work per step of the load, in member ids taken (see _addStored()); an
  // entity read counts LOAD_ENTITY of them: a member id takes some 35
  // bytecode instructions, an entity up to 620 (a date/time one; a group
  // 540, a switch 400). The simulator ends a callback after 120000 of them
  // on some devices (see BUILD_STEP), and getInitialView() loads the first
  // step - with whatever else it does in the same budget. Measured on a
  // Forerunner 255 (release build), with 72 date/time entities and with
  // groups of 12 members: getInitialView() takes up to 48000 with its
  // step, a step in a job up to 44000. A flat list of up to 72 entities
  // loads in one step.
  (:fullmem)
  const LOAD_STEP = 1250;
  (:fullmem)
  const LOAD_ENTITY = 18;

  // The import in progress (see importEntities()), null when none is.
  //   _importGroups:  the groups it fetches, each once, in the order they
  //                   were found - breadth first, the imported group first
  //   _importMembers: index for index, the entity_id Arrays of their
  //                   responses (null until the response is in)
  //   _importNext:    the next group to fetch
  //   _importAwaiting: the group whose response is awaited, null while no
  //                   request is out
  //   _importMissing: nested groups left out: they answered 404, or with a
  //                   response too large for this watch
  //   _importTooLarge: the first of the latter, for the message
  //   _importIds:     every member id of the responses so far, and of the
  //                   list in memory, each once (see _shareIds())
  (:fullmem)
  var _importGroups = null;
  (:fullmem)
  var _importMembers = null;
  (:fullmem)
  var _importNext = 0;
  (:fullmem)
  var _importAwaiting = null;
  (:fullmem)
  var _importMissing = null;
  (:fullmem)
  var _importTooLarge = null;
  (:fullmem)
  var _importIds = null;

  // The new list while the import builds it, over several deferred jobs
  // (see _continueBuild()):
  //   _buildList:     the new list so far
  //   _buildIds:      its ids, index for index - then the ids left out for
  //                   lack of memory, so that every id is counted once
  //   _buildMembers:  index for index with _importGroups, the member ids
  //                   of each group as far as they have an entity
  //   _buildGroup, _buildPos: the next member id to take
  //   _buildRootCount: the members of the imported group itself (the first
  //                   of the list); the rest are nested
  //   _buildFull:     the free-heap floor was reached
  (:fullmem)
  var _buildList = null;
  (:fullmem)
  var _buildIds = null;
  (:fullmem)
  var _buildMembers = null;
  (:fullmem)
  var _buildGroup = 0;
  (:fullmem)
  var _buildPos = 0;
  (:fullmem)
  var _buildRootCount = 0;
  (:fullmem)
  var _buildFull = false;

  // Work per deferred job of the build, in member ids taken; a new Entity
  // counts BUILD_NEW_ENTITY more. The simulator ends a callback after
  // 120000 bytecode instructions on some devices (the Forerunner 255 among
  // the full-memory ones, see its watchdogCount). Measured there, with 250
  // entities in twelve groups: a member id whose entity is reused takes
  // about 150 of them, one that needs a new Entity about 300. 200 keeps a
  // job near 30000 whatever the groups hold.
  (:fullmem)
  const BUILD_STEP = 200;
  (:fullmem)
  const BUILD_NEW_ENTITY = 1;

  // A refresh chain that stopped at the free-heap floor inside a response
  // callback and goes on from the deferred job (see _continueRefresh()).
  var _refreshPaused = false;

  // Records in storage, as of the last load or store.
  var _storedChunks = 0;

  // Set while the list in memory comes from the key of an earlier release
  // and is not stored as records yet (see _migrateStoredEntities()).
  var _oldKeys = false;

  // Free-heap floor, in bytes. Below this we stop allocating rather than let
  // the VM throw Out Of Memory. Measured on Instinct 2X (64 KB widget budget):
  // parsing one entity's HTTP response costs ~2.0 KB and a 12-member group
  // response ~2.4 KB, so a request issued with less than this free cannot
  // complete. Bigger devices never come near it.
  const MIN_FREE_MEMORY = 3500;

  function initClient() {
    client = new Client();
  }

  function getGroup() {
    var group = Utils.getProperty("group", "Garmin");

    if (group == null || group.length() == 0) {
      return null;
    }

    if (group.find(".") == null) {
      group = "group." + group;
    }

    return group;
  }

  function getEntities() {
    return _entities;
  }

  // The entities of the given types for a root listing. With TYPE_GROUP
  // among the types the members of nested groups only are left out: they
  // are listed inside their groups (see getGroupMembers()). Without it the
  // listing has no groups to open, so it is flat: every entity of its
  // types, wherever it is - in list order: the imported group's members,
  // then the nested ones, then those of the "scenes" setting. (The
  // "Scenes" view: a scene kept in a nested group must be reachable.)
  // The views ask for this at every redraw, so the type is looked up
  // natively (Array.indexOf() compares Numbers by value).
  (:fullmem)
  function getEntitiesByTypes(types) {
    var entities = new [0];
    var flat = types.indexOf(Entity.TYPE_GROUP) < 0;

    for (var i = 0; i < _entities.size(); i++) {
      var entity = _entities[i];

      if ((flat || !entity.isNested()) && types.indexOf(entity.getType()) >= 0) {
        entities.add(entity);
      }
    }

    return entities;
  }

  (:lowmem)
  function getEntitiesByTypes(types) {
    var entities = new [0];

    for (var eI = 0; eI < _entities.size(); eI++) {
      var match = false;

      for (var tI = 0; tI < types.size(); tI++) {
        if (_entities[eI].getType() == types[tI]) {
          match = true;
          break;
        }
      }

      if (match) {
        entities.add(_entities[eI]);
      }
    }

    return entities;
  }

  // Looked up in _ids: Array.indexOf() compares Strings by their
  // characters, and natively - a loop in Monkey C over 250 entities costs
  // 3000 instructions of the watchdog's budget, and a group's members are
  // looked up at every redraw. The loop stays for the external entities
  // behind the indexed ones - only for them: a member id without an entity
  // (left out at the free-heap floor) would walk the whole list at every
  // redraw.
  (:fullmem)
  function getEntity(id) {
    var i = _ids.indexOf(id);

    if (i >= 0 && i < _entities.size() && _entities[i].getId().equals(id)) {
      return _entities[i];
    }

    for (i = _ids.size(); i < _entities.size(); i++) {
      if (_entities[i].getId().equals(id)) {
        return _entities[i];
      }
    }

    return null;
  }

  (:lowmem)
  function getEntity(id) {
    var entity = null;

    for (var i = 0; i < _entities.size(); i++) {
      if (_entities[i].getId().equals(id)) {
        entity = _entities[i];
        break;
      }
    }

    return entity;
  }

  // What a view lists inside a group: the members of the group at the end
  // of `path`, as Entity objects, in Home Assistant's order - possibly none.
  //
  // `path` holds the ids of the groups the view is in, outermost first: the
  // first one a group at the root (not nested), each further one a member
  // of the one before it.
  //
  // Left out: member ids without an entity (left out by the import for
  // lack of memory, or not loaded from storage), entities of TYPE_UNKNOWN,
  // and any group on `path` - a group that holds itself or a group around
  // it would otherwise lead in a circle.
  //
  // Returns null when `path` is empty, or no longer leads to a group: one
  // of its groups is gone, nested, or no longer holds the next one (after
  // an import). The view then goes back to the root. A group that was
  // never imported (see needsImport()) counts as one without members.
  //
  // A new Array at every call; the Entity objects are those of the list.
  (:fullmem)
  function getGroupMembers(path) {
    var members = null;

    for (var i = 0; i < path.size(); i++) {
      var group = getEntity(path[i]);

      if (
        group == null
        || group.getType() != Entity.TYPE_GROUP
        || (i == 0 ? group.isNested() : members.indexOf(path[i]) < 0)
      ) {
        return null;
      }

      members = group.getMembers();

      if (!(members instanceof Lang.Array)) {
        members = [];
      }
    }

    if (members == null) {
      return null;
    }

    var entities = new [0];

    for (var i = 0; i < members.size(); i++) {
      var entity = getEntity(members[i]);

      if (entity != null && entity.getType() != Entity.TYPE_UNKNOWN && path.indexOf(members[i]) < 0) {
        entities.add(entity);
      }
    }

    return entities;
  }

  // Whether the launch imports the group instead of refreshing the list:
  // nothing is stored - or a group in the list was never imported, as
  // after the update from 3.1.0 or earlier, which stored a nested group as
  // an entity of its own without members. An import gives every group a
  // member list, so this happens once. (An entity of the "scenes" setting
  // is never a group: Utils.getScenesFromSettings() gives every id it
  // returns a "scene." in it, which makes it a scene.)
  (:fullmem)
  function needsImport() {
    for (var i = 0; i < _entities.size(); i++) {
      var entity = _entities[i];

      if (
        entity.getType() == Entity.TYPE_GROUP
        && !(entity.getMembers() instanceof Lang.Array)
      ) {
        return true;
      }
    }

    return _entities.size() == 0;
  }

  // Writes the entity list, one record at a time (see STORAGE_KEY). Returns
  // true when every record was written.
  function storeEntities() {
    Utils.logMem("storeEntities:enter", null);

    // Not while a long list is still loading (see _loadStep()): the records
    // behind the part that is in would be dropped.
    if (_loadNext != null) {
      return false;
    }

    // Skipping the write costs only the offline copy of this session's
    // changes - far better than an Out Of Memory crash. The records already
    // stored stay valid.
    if (Utils.freeMemory() < STORE_MIN_FREE) {
      Utils.debugLog("storeEntities: skipped, low memory", null, null);
      return false;
    }

    var size = 1 + STORE_CHUNK * Entity.STORED_FIELDS;
    var count = _entities.size();
    var i = 0;
    var chunks = 0;

    // Runs once for an empty list too: an empty record 0 says "stored, and
    // empty", where no record at all sends the next launch looking for the
    // lists of earlier releases (see loadStoredEntities()).
    do {
      var chunk = new [size];
      var slot = 1;

      chunk[0] = Entity.STORED_FIELDS;

      while (i < count && slot < size) {
        // External (settings-defined) entities are never stored.
        if (!_entities[i].isExternal()) {
          slot = _entities[i].writeToStorage(chunk, slot);
        }
        i++;
      }

      if (slot == 1 && chunks > 0) {
        // Only external entities were left: no empty record at the end.
        break;
      }

      // Application.Storage throws when the store has no room left. The
      // records written so far stay, with the old ones behind them - all of
      // them complete, and the next store puts it right.
      try {
        App.Storage.setValue(STORAGE_KEY + chunks, chunk);
      } catch (e) {
        Utils.debugLog("storeEntities: setValue failed", null, null);

        if (_oldKeys) {
          // The list of an earlier release is still under its old key, and
          // complete there. Records that hold only its first part must not
          // stand in for it: without record 0, the next launch reads the
          // old key again.
          App.Storage.deleteValue(STORAGE_KEY + 0);
        }
        return false;
      }

      // Released before the next one is built.
      chunk = null;
      chunks++;

      // Counted at once: should a later write throw, the next store still
      // knows of every record there is.
      if (chunks > _storedChunks) {
        _storedChunks = chunks;
      }
    } while (i < count);

    // A shorter list: drop the records behind it, last first, so that what
    // is stored is a run from record 0 at every moment.
    while (_storedChunks > chunks) {
      _storedChunks--;
      App.Storage.deleteValue(STORAGE_KEY + _storedChunks);
    }

    _storedChunks = chunks;

    if (_oldKeys) {
      // The list exists as records now - only now may its old key go. That
      // is this store whichever it is: the one of the migration at launch
      // or, if that one was skipped or failed, a later one.
      _oldKeys = false;
      _dropOldKeys();
    }

    Utils.logMem("storeEntities:done n", chunks);
    return true;
  }

  function loadScenesFromSettings() {
    // A long list is still loading (see _loadStep()): the external entities
    // come behind it once it is complete, from the settings as they are
    // then. getEntity() expects them behind the indexed ones.
    if (_loadNext != null) {
      return;
    }

    var scenes = Utils.getScenesFromSettings();

    // Snapshot the icon of each external entity before removal so a refreshed
    // icon (set during refreshAllEntities) survives the rebuild below.
    // Without this, the recreated entity always has icon=null and the mdi
    // override never applies to scenes loaded from the "scenes" setting.
    var preservedIcons = {};

    // first remove all external scenes to make sure we are not persisting any old scenes
    var entitiesToRemove = new [0];
    for (var i = 0; i < _entities.size(); i++) {
      if (_entities[i].isExternal()) {
        _keepIcon(_entities[i], preservedIcons);
        entitiesToRemove.add(_entities[i]);
      }
    }
    for (var i = 0; i < entitiesToRemove.size(); i++) {
      _entities.remove(entitiesToRemove[i]);
    }
    entitiesToRemove = null;

    for (var i = 0; i < scenes.size(); i++) {
      var entity = getEntity(scenes[i][0]);

      if (entity != null) {
        // We only set the name if it's different than the id
        if (!scenes[i][0].equals(scenes[i][1])) {
          entity.setName(scenes[i][1]);
        }
      } else {
        var newEntity = new Entity({
          :id => scenes[i][0],
          :name => scenes[i][1],
          :state => "scening",
          :ext => true
        });

        // Restore the icon that was fetched before the rebuild (if any).
        _restoreIcon(newEntity, preservedIcons);

        _entities.add(newEntity);
      }
    }
  }

  // The two halves of loadScenesFromSettings()'s icon snapshot. Entities
  // have no icon on the 64 KB tier (see Entity._mIcon).
  (:fullmem)
  function _keepIcon(entity, icons) {
    var icon = entity.getIcon();

    if (icon != null) {
      icons[entity.getId()] = icon;
    }
  }

  (:lowmem)
  function _keepIcon(entity, icons) {
  }

  (:fullmem)
  function _restoreIcon(entity, icons) {
    var id = entity.getId();

    if (icons.hasKey(id)) {
      entity.setIcon(icons[id]);
    }
  }

  (:lowmem)
  function _restoreIcon(entity, icons) {
  }

  // The same on both tiers, but for _ids, the groups' member lists (see
  // _shareIds() and _linkGroups()) and the steps (see _loadStep()).
  (:fullmem)
  function loadStoredEntities() {
    _entities = new [0];
    _ids = new [0];
    _loadIds = new [0];
    _storedChunks = 0;

    _loadStep();
  }

  // Reads records for LOAD_STEP of work - every record, for the list that
  // fits one step, as nearly every one does. A longer one goes on in a job
  // per step: getInitialView() opens on the part that is in (the members
  // of the imported group come first), and until the last step nothing
  // stores, refreshes or imports (see _loadNext).
  (:fullmem)
  function _loadStep() {
    var chunk = App.Storage.getValue(STORAGE_KEY + _storedChunks);

    if (chunk == null && _storedChunks == 0) {
      // Nothing in this layout yet: an update from an earlier release, or a
      // first launch. Leaves record 0 behind either way, so this runs once.
      _migrateStoredEntities();
    }

    var budget = LOAD_STEP;

    // Ends at the first missing record - or one that is no Array at all.
    // Every record is counted, also when _addStored() takes nothing from it
    // any more: the next store must know how many there are to drop.
    while (chunk instanceof Lang.Array) {
      if (budget <= 0) {
        _loadNext = _loadNext == true;
        Scheduler.schedule(:loadStep, Utils.method(Hass, :_loadStep), Scheduler.MIN_DELAY);
        return;
      }

      budget -= _addStored(chunk, 0);
      _storedChunks++;
      chunk = null;
      chunk = App.Storage.getValue(STORAGE_KEY + _storedChunks);
    }

    var waiting = _loadNext;

    _loadNext = null;

    // A job of its own: getInitialView() loads the list, and all it does
    // counts against one watchdog budget - with 200 entities on a
    // Forerunner 255 the budget was spent before the first request went
    // out. Equal Strings meanwhile: every lookup compares characters. Only
    // if a group lists members.
    if (_loadIds.size() > 0) {
      Scheduler.schedule(:linkGroups, Utils.method(Hass, :_linkGroups), Scheduler.MIN_DELAY);
    }

    _loadIds = null;

    loadScenesFromSettings();

    // Before the first screen: the stored states, brought up to date by the
    // background refresh (see BgRefreshDelegate).
    _loadBackgroundStates();

    Utils.debugLog("Loaded entities: ", _entities, " total");

    if (waiting != null) {
      // The last of several steps, in a job. A process the sync started for
      // itself has no view to update (see WifiLte.prepare()).
      if (!WifiLte._headless) {
        Ui.requestUpdate();
      }

      if (waiting) {
        // In a job of its own: it walks the whole list as well.
        Scheduler.schedule(:loadStep, new Lang.Method(App.getApp(), :runStartupWork), Scheduler.MIN_DELAY);
      }
    }
  }

  // From App.runStartupWork(): while a long list is still loading, notes
  // that the last step runs it (see _loadStep()), and returns true.
  (:fullmem)
  function deferStartupWork() {
    if (_loadNext == null) {
      return false;
    }

    _loadNext = true;
    return true;
  }

  (:lowmem)
  function loadStoredEntities() {
    _entities = new [0];
    _storedChunks = 0;

    var chunk = App.Storage.getValue(STORAGE_KEY + 0);

    if (chunk == null) {
      // Nothing in this layout yet: an update from an earlier release, or a
      // first launch. Leaves record 0 behind either way, so this runs once.
      _migrateStoredEntities();
    }

    // Ends at the first missing record - or one that is no Array at all.
    // Every record is counted, also when _addStored() takes nothing from it
    // any more: the next store must know how many there are to drop.
    while (chunk instanceof Lang.Array) {
      _addStored(chunk, 0);
      _storedChunks++;
      chunk = null;
      chunk = App.Storage.getValue(STORAGE_KEY + _storedChunks);
    }

    loadScenesFromSettings();

    Utils.debugLog("Loaded entities: ", _entities, " total");
  }

  // Adds the entities of one stored Array. A record names its slots per
  // entity in slot 0; the flat Arrays of earlier releases start with an
  // entity id instead and have `stride` slots per entity.
  //
  // Stops at the free-heap floor, as the import does: a list that no longer
  // fits - after an update that left less heap - comes up short instead of
  // ending every launch in a crash. The next store then writes what did fit.
  //
  // An id that is there already is skipped: a store cut short after the
  // group changed leaves new records in front of old ones, and an entity
  // that moved between them is in both. On :fullmem that is looked up in
  // _ids, natively: getInitialView() loads the list, and a lookup in a loop
  // per entity (n^2/2 iterations) ended it with "Watchdog Tripped" from some
  // 150 entities on.
  //
  // Returns the work done, for the steps of the load (see LOAD_STEP).
  (:fullmem)
  function _addStored(stored, stride) {
    var i = 0;
    var work = 0;

    if (stored.size() > 0 && stored[0] instanceof Lang.Number) {
      stride = stored[0];
      i = 1;
    }

    if (stride < Entity.STORED_FIELDS_MIN) {
      // Damaged. (And 0 would never end the loop below.)
      return work;
    }

    while (i + stride <= stored.size() && Utils.freeMemory() >= MIN_FREE_MEMORY) {
      var entity = Entity.createFromStorage(stored, i, stride);

      work += LOAD_ENTITY;

      if (entity != null && _ids.indexOf(entity.getId()) < 0) {
        var members = entity.getMembers();

        // An id a group before listed takes that group's String (see
        // _shareIds()) until _linkGroups().
        if (members instanceof Lang.Array) {
          _shareIds(members, _loadIds);
          work += members.size();
        }

        _entities.add(entity);
        _ids.add(entity.getId());
      }
      i += stride;
    }

    return work;
  }

  (:lowmem)
  function _addStored(stored, stride) {
    var i = 0;

    if (stored.size() > 0 && stored[0] instanceof Lang.Number) {
      stride = stored[0];
      i = 1;
    }

    if (stride < Entity.STORED_FIELDS_MIN) {
      // Damaged. (And 0 would never end the loop below.)
      return;
    }

    while (i + stride <= stored.size() && Utils.freeMemory() >= MIN_FREE_MEMORY) {
      var entity = Entity.createFromStorage(stored, i, stride);

      if (entity != null && getEntity(entity.getId()) == null) {
        _entities.add(entity);
      }
      i += stride;
    }
  }

  // Replaces every String in `ids` of which `seen` holds an equal one by
  // that one, and adds the others to `seen`. Groups that share members - a
  // light in its room and in "All lights" - list the same id many times, and
  // each of them, as read from a response or from storage, is a copy of its
  // own: 15 bytes and the characters. Kept until the list is built or
  // linked, eight groups that each list the same 45 lights took 19 kB - more
  // than a 128 KB watch has free at that point.
  (:fullmem)
  function _shareIds(ids, seen) {
    for (var i = 0; i < ids.size(); i++) {
      var id = ids[i];

      if (id instanceof Lang.String) {
        var k = seen.indexOf(id);

        if (k >= 0) {
          ids[i] = seen[k];
        } else {
          seen.add(id);
        }
      }
    }
  }

  // Points the member ids of every group at the member entities' own id
  // Strings - the members of a group usually come after it in the list, so
  // only once all of it is loaded (the job _loadStep() schedules).
  // Until then they are shared between the groups (see _addStored()). An
  // id without an entity (the load stopped at the free-heap floor) stays as
  // it is; getGroupMembers() leaves it out. After an import in between,
  // every member is the entity's own String already: no harm done.
  (:fullmem)
  function _linkGroups() {
    for (var i = 0; i < _entities.size(); i++) {
      var members = _entities[i].getMembers();

      if (members instanceof Lang.Array) {
        for (var m = 0; m < members.size(); m++) {
          var k = _ids.indexOf(members[m]);

          if (k >= 0) {
            members[m] = _ids[k];
          }
        }
      }
    }
  }

  // Reads the list an earlier release stored (see STORAGE_KEY_V3) and writes
  // it as records right away - at launch the heap is at its emptiest. The
  // old keys go only once a store went through (see _oldKeys): if this one
  // is skipped or fails, a later one of this session does it, and if none
  // does, the next launch finds no record 0 and comes here again. (2.2.0
  // changed its key without reading the old one, and the update showed "No
  // entities configured".)
  (:fullmem)
  function _migrateStoredEntities() {
    var stride = Entity.STORED_FIELDS_V3;
    var stored = App.Storage.getValue(STORAGE_KEY_V3);

    if (stored == null) {
      stride = Entity.STORED_FIELDS_MIN;
      stored = App.Storage.getValue(STORAGE_KEY_V2);
    }

    if (stored instanceof Lang.Array) {
      _addStored(stored, stride);
    } else {
      _loadLegacyStoredEntities();
    }

    // Gone before the records are built.
    stored = null;

    _oldKeys = true;
    storeEntities();

    Utils.debugLog("Migrated entities: ", _entities, " total");
  }

  (:fullmem)
  function _dropOldKeys() {
    App.Storage.deleteValue(STORAGE_KEY_V3);
    App.Storage.deleteValue(STORAGE_KEY_V2);
    App.Storage.deleteValue(STORAGE_KEY_LEGACY);
  }

  // On the 64 KB tier both keys hold six slots per entity. v2 comes first:
  // where both exist, v3 is the list 2.2.0 left behind (see STORAGE_KEY_V3).
  // The Dictionary format before 2.1.0 is not read here: its reader costs
  // more code than this tier can spare for a release that ran out of memory
  // on it. Such an install starts with an empty list and imports its group
  // again.
  (:lowmem)
  function _migrateStoredEntities() {
    var stored = App.Storage.getValue(STORAGE_KEY_V2);

    if (stored == null) {
      stored = App.Storage.getValue(STORAGE_KEY_V3);
    }

    if (stored instanceof Lang.Array) {
      _addStored(stored, Entity.STORED_FIELDS);
    }

    stored = null;

    _oldKeys = true;
    storeEntities();
  }

  (:lowmem)
  function _dropOldKeys() {
    App.Storage.deleteValue(STORAGE_KEY_V2);
    App.Storage.deleteValue(STORAGE_KEY_V3);
  }

  // Reads the pre-2.0.4 format (one Dictionary per entity). Its key is
  // deleted by _dropOldKeys() once the records are written - not here, as
  // it used to be: without a refresh to store the list again, that lost it.
  (:fullmem)
  function _loadLegacyStoredEntities() {
    var stored = App.Storage.getValue(STORAGE_KEY_LEGACY);

    if (!(stored instanceof Lang.Array)) {
      return;
    }

    for (var i = 0; i < stored.size(); i++) {
      var entity = Entity.createFromDict(stored[i]);
      if (entity != null) {
        _entities.add(entity);
        _ids.add(entity.getId());
      }
    }
  }

  function _onReceiveEntity(err, data) {
    Utils.logMem("onReceiveEntity queue", _entitiesToRefresh);
    if (err != null) {
      if (data != null && data[:context] != null && data[:context][:callback] != null) {
        data[:context][:callback].invoke(err, null);
      } else {
        App.getApp().viewController.showError(err);
      }
      return;
    }

    // Validate data structure before proceeding
    if (data == null || data[:body] == null || data[:body]["entity_id"] == null) {
      Utils.debugLog("Invalid entity data received", null, null);
      if (data != null && data[:context] != null && data[:context][:callback] != null) {
        data[:context][:callback].invoke(new Error(Error.ERROR_UNKNOWN), null);
      }
      return;
    }

    var entity = getEntity(data[:body]["entity_id"]);

    // If entity doesn't exist, skip processing but still invoke callback to continue chain
    if (entity == null) {
      Utils.debugLog("Entity not found: ", data[:body]["entity_id"], null);
      // Always try to invoke callback to prevent breaking the refresh chain
      if (data[:context] != null && data[:context][:callback] != null) {
        data[:context][:callback].invoke(null, null);
      } else {
        // Fallback: continue refreshing remaining entities if we're in a batch refresh
        _refreshPendingEntities(null, null);
      }
      return;
    }

    var name = null;
    var state = null;
    var sensorClass = null;
    var sensorClassStr = null;
    var icon = null;
    var deviceClass = null;

    if (data[:body]["attributes"] != null) {
      name = data[:body]["attributes"]["friendly_name"];

      // Home Assistant only sends `icon` when the entity has a custom icon set.
      icon = data[:body]["attributes"]["icon"];

      // Raw device_class string (e.g. "battery") — used as an icon fallback
      // when no custom `icon` is set.
      deviceClass = data[:body]["attributes"]["device_class"];

      if (data[:body]["attributes"]["unit_of_measurement"] != null && entity.getType() != Entity.TYPE_INPUT_NUMBER) {
        // input_number/number keep a plain numeric value so it can be parsed for editing
        state = data[:body]["state"] + data[:body]["attributes"]["unit_of_measurement"];
      } else {
        state = data[:body]["state"];
      }

      if (data[:body]["attributes"]["device_class"] != null) {
        sensorClassStr = data[:body]["attributes"]["device_class"];
        if (sensorClassStr.find("temperature") != null) {
          sensorClass = SENSOR_TEMPERATURE;
        } else if (sensorClassStr.find("humidity") != null) {
          sensorClass = SENSOR_HUMIDITY;
        } else if (sensorClassStr.find("carbon_dioxide") != null) {
          sensorClass = SENSOR_CO2;
        } else if (sensorClassStr.find("pm25") != null) {
          sensorClass = SENSOR_PM;
        } else if (sensorClassStr.find("pm10") != null) {
          sensorClass = SENSOR_PM;
        } else if (sensorClassStr.find("energy") != null) {
          sensorClass = SENSOR_ENERGY;
        } else if (sensorClassStr.find("water") != null) {
          sensorClass = SENSOR_WATER;
        } else if (sensorClassStr.find("gas") != null) {
          sensorClass = SENSOR_GAS;
        }
      } else {
        sensorClass = SENSOR_OTHER;
      }

      _applyExtendedAttributes(entity, data[:body]["attributes"]);
    } else {
      state = data[:body]["state"];
      sensorClass = SENSOR_OTHER;
    }

    if (name != null) {
      entity.setName(name);
    }

    if (state != null) {
      entity.setState(_formatEntityState(entity, state));
    } else {
      entity.setState(Entity.STATE_UNKNOWN);
    }

    if (sensorClass != null) {
      entity.setSensorClass(sensorClass);
    }

    _applyIconAttributes(entity, icon, deviceClass);

    if (data[:context] != null && data[:context][:callback] != null) {
      data[:context][:callback].invoke(null, entity);
    }
  }

  // Reflects the current icon / device_class attributes (null clears a
  // previously stored value).
  (:fullmem)
  function _applyIconAttributes(entity, icon, deviceClass) {
    entity.setIcon(icon);
    entity.setDeviceClass(deviceClass);
  }

  // Lean build: Utils.getMdiIconDrawable() always returns null there, so
  // nothing reads these. Not storing them keeps every entity's icon string
  // (e.g. "mdi:television-classic") out of the heap for the app's lifetime,
  // and out of the dictionary storeEntities() serialises.
  (:lowmem)
  function _applyIconAttributes(entity, icon, deviceClass) {
  }

  // input_number/number's raw HA state string (e.g. "85.0") doesn't
  // necessarily match the precision implied by its step - reformat it the
  // same way the optimistic update in onSetInputNumberValueCompleted()
  // already does, or a refresh right after confirming a value flips the
  // display from the just-confirmed "85" back to HA's own "85.0".
  // :fullmem-only since it needs entity.getStep()/Utils.formatNumberForStep,
  // both editing-only; 64 KB widget devices just display HA's raw state.
  (:fullmem)
  function _formatEntityState(entity, state) {
    if (entity.getType() == Entity.TYPE_INPUT_NUMBER) {
      return Utils.formatNumberForStep(state, entity.getStep());
    }
    return state;
  }

  (:lowmem)
  function _formatEntityState(entity, state) {
    return state;
  }

  // select/input_select's options and input_number/number's min/max/step -
  // editing-only data (see Entity._mOptions and friends), so this is
  // :fullmem-only; on 64 KB widget devices (:lowmem, see monkey.jungle)
  // these entities are read-only and never read these attributes.
  //
  // A group keeps its member ids where a select keeps its options (see
  // Entity._mOptions): an `options` attribute must not replace them. Those
  // change at an import only.
  (:fullmem)
  function _applyExtendedAttributes(entity, attributes) {
    if (attributes["options"] != null && entity.getType() != Entity.TYPE_GROUP) {
      entity.setOptions(attributes["options"]);
    }
    if (attributes["min"] != null) {
      entity.setMin(attributes["min"]);
    }
    if (attributes["max"] != null) {
      entity.setMax(attributes["max"]);
    }
    if (attributes["step"] != null) {
      entity.setStep(attributes["step"]);
    }
  }

  (:lowmem)
  function _applyExtendedAttributes(entity, attributes) {
  }

  function refreshEntity(entity, callback) {
    client.getEntity(
      entity.getId(),
      {
        :entity => entity,
        :callback => callback
      },
      Utils.method(Hass, :_onReceiveEntity)
    );
  }

  function _refreshPendingEntities(error, noop) {
    if (error != null && !_continueRefreshOnError) {
      _refreshActive = false;

      // A chain that paused for the deferred job ends here as well: that job
      // must not go on with it once the error is on screen.
      _refreshPaused = false;
      App.getApp().viewController.removeLoader();
      App.getApp().viewController.showError(error);

      // We need to finalize with reading the scenes from settings again,
      // so that the name config takes precedence
      loadScenesFromSettings();

      storeEntities();

      Ui.requestUpdate();
      return;
    }

    if(noop != null && noop.isTransitional()){
      _transitionalEntities.add(noop);
      // Every transitional entity in a chain lands here; the keyed job is
      // simply moved. The dedicated timer this used to have was start()ed
      // again for each of them while still running, which may
      // (undocumented) raise "Too Many Timers Error" (#101).
      Scheduler.schedule(:transitional, Utils.method(Hass, :_refreshTransitionalEntities), 2000);
    }

    _continueRefresh(false);
  }

  // The next step of a refresh chain. `released` says whether the response
  // before it is gone: false inside a response callback, true from the
  // deferred job.
  function _continueRefresh(released) {
    if (_entitiesToRefresh.size() > 0 && Utils.freeMemory() < MIN_FREE_MEMORY) {
      if (!released) {
        // A response callback runs inside OAuthClient.onWebResponse(), whose
        // frame still holds the parsed body - about 2 kB that are free again
        // the moment this returns, and before the next response is parsed.
        // Giving up here stopped a refresh 6 to 9 entities short of what the
        // floor is meant to allow - and on a list loaded from storage, where
        // the heap is as full at the first response as at the last, it
        // stopped the whole refresh after one entity. So ask again from the
        // deferred job; the cost is one timer round trip per step, and only
        // this close to the floor.
        _refreshPaused = true;
        _scheduleDeferred();
        return;
      }

      // Not enough heap left to parse another response. Abandon the rest of
      // the chain; those entities keep their last known state instead of the
      // whole app dying mid-refresh.
      Utils.debugLog("refresh: stopped early, low memory, ", _entitiesToRefresh, " left");
      _entitiesToRefresh = new [0];
    }

    if (_entitiesToRefresh.size() > 0) {
      var entity = _entitiesToRefresh[0];

      _entitiesToRefresh.remove(entity);

      // Add null check for entity before refreshing
      if (entity != null) {
        refreshEntity(entity, Utils.method(Hass, :_refreshPendingEntities));
      } else {
        // Skip null entity and continue with next
        _continueRefresh(released);
      }
    } else {
      _refreshActive = false;

      // Finish on a fresh stack rather than inline. This branch runs inside
      // OAuthClient.onWebResponse(), whose frame still holds the last parsed
      // response body - a couple of KB. Storing the entities while that
      // response is still live is a peak a 64 KB device cannot afford at the
      // end of a group import.
      _scheduleDeferred();
    }
  }

  // Defers work that must not run on an HTTP response's stack, where the
  // parsed body is still live. By the time the :deferred job runs (see
  // Scheduler), onWebResponse() has returned and the response is
  // collectable.
  function _scheduleDeferred() {
    Scheduler.schedule(:deferred, Utils.method(Hass, :_runDeferred), Scheduler.MIN_DELAY);
  }

  // The one :deferred job covers all three kinds of deferred work: building
  // an imported group, going on with a refresh chain that paused at the
  // free-heap floor, and finishing a refresh. A pending import wins: it ends
  // by starting a refresh, which schedules the job again to finish - or,
  // without the phone, schedules it right away (see
  // _buildImportedEntities()).
  //
  // On :fullmem an import is a run of such jobs (see importEntities()): one
  // after every group's response, then the steps of the build. While it is
  // under way the job is the import's alone - scheduled by the refresh
  // chain of the list before it, which the import stopped, it does nothing:
  // that chain's finish must not take the import's loader away, and while a
  // response is awaited there is nothing to go on with.
  (:fullmem)
  function _runDeferred() {
    if (_importGroups != null) {
      if (_importAwaiting == null) {
        _advanceImport();
      }
      return;
    }

    if (_refreshPaused) {
      _refreshPaused = false;

      if (!_canRefresh()) {
        // The connection went since the chain paused: every further
        // request would fail. End the chain here.
        _entitiesToRefresh = new [0];
      }

      _continueRefresh(true);
      return;
    }

    _finishRefresh();
  }

  (:lowmem)
  function _runDeferred() {
    if (_pendingImportIds != null) {
      _buildImportedEntities();
      return;
    }

    if (_refreshPaused) {
      _refreshPaused = false;

      if (!_canRefresh()) {
        // The connection went since the chain paused: every further
        // request would fail. End the chain here.
        _entitiesToRefresh = new [0];
      }

      _continueRefresh(true);
      return;
    }

    _finishRefresh();
  }

  // Tail of a completed refresh chain. Runs as the deferred job (see
  // _scheduleDeferred()), so the HTTP response that triggered it has already
  // been released.
  function _finishRefresh() {
    Utils.logMem("finishRefresh:enter", null);

    // We need to finalize with reading the scenes from settings again,
    // so that the name config takes precedence
    loadScenesFromSettings();

    storeEntities();

    Ui.requestUpdate();

    App.getApp().viewController.removeLoader();

    Utils.logMem("finishRefresh:done", null);
  }

  // The background refresh's interval in minutes (setting
  // "backgroundRefresh"), 0 when off. Temporal events run 5 minutes apart
  // at the least, so anything from 1 to 4 counts as 5.
  (:fullmem :bgrefresh)
  function backgroundMinutes() {
    var minutes = Utils.getProperty("backgroundRefresh", 0);

    if (!(minutes instanceof Lang.Number) || minutes <= 0) {
      return 0;
    }

    return minutes < 5 ? 5 : minutes;
  }

  // Registers the temporal event of the background refresh at the interval
  // of the setting, or removes it when the setting is 0 or nobody is logged
  // in - a run would wake the watch for nothing. Called at every launch and
  // settings change: a setting changed while the widget is closed takes
  // effect at the next launch.
  //
  // Turning it off also drops what the last run stored. Kept, it would be
  // applied over the stored list once the setting is on again - older than
  // that list by then.
  (:fullmem :bgrefresh)
  function syncBackgroundEvent() {
    var minutes = backgroundMinutes();

    try {
      var registered = Background.getTemporalEventRegisteredTime();

      if (minutes > 0 && client.isLoggedIn()) {
        if (!(registered instanceof Time.Duration) || registered.value() != minutes * 60) {
          Background.registerForTemporalEvent(new Time.Duration(minutes * 60));
        }
      } else if (registered != null) {
        Background.deleteTemporalEvent();
        App.Storage.deleteValue(HassControlApp.BG_DATA_KEY);
      }
    } catch (e) {
      // InvalidBackgroundTimeException cannot happen at 5 minutes and more
      // (see backgroundMinutes()); nothing here may stop the launch.
      Utils.debugLog("syncBackgroundEvent failed", null, null);
    }
  }

  // At the end of the load at launch (_loadStep()): registers the event
  // (see syncBackgroundEvent()), then applies what the last run stored and
  // writes it to the records. In this order: turning the setting off drops
  // the data, which would be applied otherwise.
  (:fullmem :bgrefresh)
  function _loadBackgroundStates() {
    syncBackgroundEvent();

    if (applyBackgroundStates()) {
      Scheduler.schedule(:bgStore, Utils.method(Hass, :_storeBackgroundStates), Scheduler.MIN_DELAY);
    }
  }

  // The data of a background run arrived while the widget is open (see
  // HassControlApp.onBackgroundData()). Returns true when it changed the
  // list. While a long list is still loading, its last step applies it
  // (see _loadStep()). While an import or a refresh chain runs, it is not
  // applied: they fetch newer states. Its states are dropped then, and it
  // counts as incomplete - kept, they would be applied at the next launch
  // over the newer ones that chain stores.
  (:fullmem :bgrefresh)
  function onBackgroundData() {
    if (_loadNext != null) {
      return false;
    }

    if (_importGroups != null || _refreshActive) {
      _dropBackgroundStates(null, false);
      return false;
    }

    if (!applyBackgroundStates()) {
      return false;
    }

    Scheduler.schedule(:bgStore, Utils.method(Hass, :_storeBackgroundStates), Scheduler.MIN_DELAY);
    return true;
  }

  // Applies what the background refresh stored (see BgRefreshDelegate) to
  // the list, unless it is no newer than the data applied before. Returns
  // true when it applied any. From the end of the load at launch and from
  // onBackgroundData(), never while the list is still loading.
  //
  // A handful of native lookups (getEntity()) per entity in the data, at
  // most BgRefreshDelegate.MAX_ENTITIES: well inside the watchdog's budget
  // of getInitialView().
  (:fullmem :bgrefresh)
  function applyBackgroundStates() {
    var data = App.Storage.getValue(HassControlApp.BG_DATA_KEY);

    if (
      !(data instanceof Lang.Array)
      || data.size() < 2
      || !(data[0] instanceof Lang.Number)
      || (_bgTime != null && data[0] - _bgTime <= 0)
    ) {
      return false;
    }

    var complete = data[1] == true;
    var applied = 0;

    for (var i = 2; i + 3 <= data.size(); i += 3) {
      var entity = getEntity(data[i]);
      var state = data[i + 1];

      if (entity == null || entity.isExternal() || !(state instanceof Lang.String)) {
        continue;
      }

      // As _onReceiveEntity() does it.
      if (data[i + 2] instanceof Lang.String && entity.getType() != Entity.TYPE_INPUT_NUMBER) {
        state = state + data[i + 2];
      }

      entity.setState(_formatEntityState(entity, state));
      applied++;

      // A cover or lock on its way: the refresh would look again shortly
      // (see _refreshPendingEntities()), so the launch must not go without
      // one.
      if (entity.isTransitional()) {
        complete = false;
      }
    }

    _bgTime = data[0];
    _bgComplete = complete;

    Utils.debugLog("Background states applied: ", applied, null);
    return applied > 0;
  }

  // The :bgStore job after applyBackgroundStates(): writes the list with
  // the background states, then drops them from the background data, whose
  // time stays (see isBackgroundFresh()). Kept, they would be applied
  // again at the next launch - over a toggle made since, say. A refresh
  // chain or import under way stores newer states itself: the background
  // states only go then, and the data counts as incomplete.
  (:fullmem :bgrefresh)
  function _storeBackgroundStates() {
    if (_importGroups != null || _refreshActive) {
      _dropBackgroundStates(_bgTime, false);
    } else if (storeEntities()) {
      _dropBackgroundStates(_bgTime, _bgComplete);
    }
  }

  // Rewrites the background data as its time and `complete`, without its
  // states - if it is the data of time `time` (null: any).
  (:fullmem :bgrefresh)
  function _dropBackgroundStates(time, complete) {
    var data = App.Storage.getValue(HassControlApp.BG_DATA_KEY);

    if (data instanceof Lang.Array && data.size() >= 2 && (time == null || data[0] == time)) {
      App.Storage.setValue(HassControlApp.BG_DATA_KEY, [data[0], complete]);
    }
  }

  // Whether the states in hand are recent enough for a launch, or a
  // "Refresh on show", to go without its refresh: the background refresh is
  // on, and the run applied last covered the whole list no longer ago than
  // its interval. The menu's refresh still refreshes.
  (:fullmem :bgrefresh)
  function isBackgroundFresh() {
    var minutes = backgroundMinutes();

    if (minutes == 0 || _bgTime == null || !_bgComplete) {
      return false;
    }

    var age = Time.now().value() - _bgTime;

    return age >= -BG_SLACK && age <= minutes * 60 + BG_SLACK;
  }

  // The devices without the background refresh (see monkey.jungle).
  (:fullmem :nobgrefresh)
  function _loadBackgroundStates() {
  }

  function refreshAllEntities(continueOnError) {
    // App.getInitialView() and the entity view's onShow() both ask for a
    // refresh at startup, which used to start two chains walking the same
    // entity list: two requests in flight, two response buffers, two queues.
    // On a 64 KB device that duplicate is a large slice of the free heap.
    if (_refreshActive || !_canRefresh()) {
      return;
    }
    _refreshActive = true;

    // A chain of the list before this one that is still paused must not go
    // on from the deferred job next to this one (see _buildImportedEntities(),
    // which starts over on a new list).
    _refreshPaused = false;

    _entitiesToRefresh = new [0];
    _continueRefreshOnError = continueOnError == true;

    for (var i = 0; i < _entities.size(); i++) {
      _entitiesToRefresh.add(_entities[i]);
    }

    _refreshPendingEntities(null, null);
  }

  // Without a connection - the phone, or Wi-Fi that is up outside a sync
  // as on Edge units (WifiLte.hasDirectConnection()) - every request of the
  // chain fails, and the first "Phone not connected" error closes the app.
  // A "Refresh on show" in onShow() would do that right while
  // ConnectionWait waits for a connection, or when the system sync screen
  // of a Wi-Fi/LTE action closes (startSync2() is documented to restart the
  // app in sync mode, but in practice the app can stay alive under that
  // screen). So refreshAllEntities() does nothing then - silently: callers
  // must not count on the refresh finishing, or on it removing a loader
  // (see _buildImportedEntities()).
  //
  // The trade-off: only the wait at launch (ConnectionWait) refreshes once
  // a connection is there. After a disconnect later on, nothing refreshes
  // by itself when the phone comes back - the stored states stay until the
  // next refresh is asked for (Refresh on show, the menu, the next launch).
  // (:fullmem only - the 64 KB devices keep the old behavior.)
  //
  // Nor does it start while an import is under way: the import ends with a
  // refresh of its own, of the new list (see importEntities()). Nor while a
  // long list is still loading: the startup work refreshes it once it is
  // complete (see _loadStep()).
  (:fullmem)
  function _canRefresh() {
    return _loadNext == null && _importGroups == null && WifiLte.hasDirectConnection();
  }

  (:lowmem)
  function _canRefresh() {
    return true;
  }

  function _refreshTransitionalEntities(){
    _entitiesToRefresh.addAll(_transitionalEntities);
    _transitionalEntities = new [0];
    _refreshPendingEntities(null, null);
  }

  (:lowmem)
  function _onReceiveEntities(err, data) {
    if (err != null) {
      App.getApp().viewController.removeLoader();
      App.getApp().viewController.showError(err);
      return;
    }

    // Validate data structure
    if (data == null || data[:body] == null || data[:body]["attributes"] == null || data[:body]["attributes"]["entity_id"] == null) {
      Utils.debugLog("Invalid entities data received", null, null);
      App.getApp().viewController.removeLoader();
      App.getApp().viewController.showError("Invalid\ngroup\nresponse");
      return;
    }

    // Hold on to the id list only, then let the deferred job build the
    // entities. Building them here would do it inside onWebResponse(), where
    // the whole parsed group response is still live - 2.4 KB for a 12-member
    // group, measured on Instinct 2X, against 1.6 KB of free heap. Keeping
    // just the id array keeps the ids (which the entities reference anyway)
    // and drops the rest of the response.
    _pendingImportIds = data[:body]["attributes"]["entity_id"];
    Utils.logMem("import:parsed n", _pendingImportIds);

    _scheduleDeferred();
  }

  // Rebuilds _entities from the imported group. Runs as the deferred job
  // (see _scheduleDeferred()), so the group response has already been
  // released.
  (:lowmem)
  function _buildImportedEntities() {
    var ids = _pendingImportIds;
    _pendingImportIds = null;

    if (ids == null) {
      return;
    }

    Utils.logMem("import:build:enter n", ids);

    // Build against the *old* list so entities still in the group are reused.
    // Clearing _entities first (as this did) made getEntity() search an empty
    // list, so every re-import allocated a fresh Entity for every member.
    var imported = new [0];
    var dropped = 0;

    for (var i = 0; i < ids.size(); i++) {
      if (Utils.freeMemory() < MIN_FREE_MEMORY) {
        dropped = ids.size() - i;
        break;
      }

      // A nested group: this tier does not show one, so it gets no entity -
      // which would cost 250 bytes and a request in every refresh.
      if (ids[i].find("group.") == 0) {
        continue;
      }

      var entity = getEntity(ids[i]);

      if (entity == null) {
        entity = new Entity({
          :id => ids[i],
          :name => ids[i],
          :state => null,
          :sensorClass => null
        });
      } else {
        entity.setExternal(false);
      }

      imported.add(entity);
    }

    _entities = imported;
    ids = null;

    Utils.logMem("import:build:done n", _entities);

    loadScenesFromSettings();

    // The entity list was just replaced, so any refresh chain still walking
    // the old list is stale. Clear the guard so this refresh always starts.
    _refreshActive = false;

    if (_canRefresh()) {
      refreshAllEntities(false);
    } else {
      // The phone dropped since the group response came in (the ~50 ms of
      // the deferral). refreshAllEntities() would do nothing at all (see
      // _canRefresh()), so _finishRefresh() would never run: the
      // "Refreshing" loader would stay up and the new list would not be
      // stored. With _pendingImportIds already cleared above, the deferred
      // job goes straight to _finishRefresh().
      _scheduleDeferred();
    }

    if (dropped > 0) {
      // Tell the user rather than silently showing a short list.
      Utils.debugLog("import: dropped ", dropped, " entities, low memory");
      App.getApp().viewController.showError(
        "Low memory:\nonly " + _entities.size() + " of " + (_entities.size() + dropped) + "\nentities loaded"
      );
    }
  }

  // showLoaderUi must be false when called from App.getInitialView()'s
  // cold-start self-heal (see below) - the runtime hasn't pushed the
  // initial view onto the Ui stack yet at that point, and showLoader()'s
  // Ui.pushView() destabilizes the simulator (and, going by the crash
  // shape, likely real hardware too) once enough Ui.requestUpdate() calls
  // land during the refresh that follows. The initial view already shows
  // "No entities" and updates once data arrives, so no loader is needed
  // there anyway.
  (:lowmem)
  function importEntities(showLoaderUi) {
    Utils.logMem("importEntities:enter", null);
    var group = getGroup();

    if (group == null) {
      App.getApp().viewController.showError("Group\nnot\nconfigured");
      return;
    }

    if (showLoaderUi) {
      App.getApp().viewController.showLoader("Refreshing");
    }

    client.getEntity(group, null, Utils.method(Hass, :_onReceiveEntities));
  }

  // On :fullmem the import follows nested groups: a member group.* is a
  // group of its own (Entity.TYPE_GROUP) whose members are imported too,
  // and theirs, breadth first - each group fetched once, however often it
  // is listed. Only then is the new list built (see _continueBuild()): the
  // members of the imported group first, in its order, then the members of
  // nested groups only. The usual refresh of all entities follows.
  //
  // All or nothing: should a request fail, the import ends with that error
  // and the list - in memory and in storage - stays as it was (see
  // _failImport()). Except for a nested group that cannot be had (see
  // _onReceiveImportGroup()), and for the groups the free heap leaves no
  // room for (see _advanceImport()): those are left out, and the import
  // goes on. Otherwise one such group would end every import - and every
  // launch after the update from 3.1.0 tries one (see needsImport()).
  //
  // Every step after a response runs as the deferred job, once the response
  // is released (see _onReceiveEntities() for why).
  //
  // See the lowmem variant for `showLoaderUi`.
  (:fullmem)
  function importEntities(showLoaderUi) {
    Utils.logMem("importEntities:enter", null);

    // Not while a long list is still loading (see _loadStep()): the build
    // takes over its entities, and the load would go on adding to the new
    // list. Only the menu could ask, in the first moments of a launch.
    if (_loadNext != null) {
      return;
    }

    var group = getGroup();

    if (group == null) {
      App.getApp().viewController.showError("Group\nnot\nconfigured");
      return;
    }

    if (showLoaderUi) {
      App.getApp().viewController.showLoader("Refreshing");
    }

    // A refresh chain of the current list ends here: the import's own
    // refresh fetches all of it again, and neither its finish nor an error
    // of it may take the import's loader away. A request it has out still
    // comes back - with nothing left to fetch and errors let pass, the chain
    // then just ends (see _runDeferred()). The second look at locks and
    // covers still moving goes the same way (_refreshTransitionalEntities()).
    _entitiesToRefresh = new [0];
    _continueRefreshOnError = true;
    Scheduler.cancel(:transitional);
    _transitionalEntities = new [0];

    if (_refreshPaused) {
      // Waiting for the deferred job, with no request out: over now.
      _refreshPaused = false;
      _refreshActive = false;
    }

    // An import that is under way starts over. Responses to its requests
    // are ignored (see _onReceiveImportGroup()).
    _endImport();

    // In lower case, as Home Assistant has every id and lists the imported
    // group, should a nested group hold it (see _continueBuild()) - the
    // setting's default is "Garmin".
    _importGroups = [group.toLower()];
    _importMembers = [null];
    _importMissing = new [0];

    // Seeded with the ids of the list in memory: an id whose entity is
    // there already is then not kept a second time until the build.
    _importIds = _ids.slice(0, null);
    _importNext = 0;

    _advanceImport();
  }

  // The next step of the import: fetch the next group, or build the new
  // list - once all of them are in, or the free-heap floor is reached. Then
  // the groups not fetched are left out (see _continueBuild()). Not before
  // the imported group itself, as up to 3.1.0: that request fails by itself
  // when its response does not fit. From importEntities(), and then as the
  // deferred job.
  (:fullmem)
  function _advanceImport() {
    if (_buildList != null) {
      _continueBuild();
      return;
    }

    if (_importNext < _importGroups.size() && (_importNext == 0 || Utils.freeMemory() >= MIN_FREE_MEMORY)) {
      _importAwaiting = _importGroups[_importNext];

      // Without a connection this calls back at once, with the error.
      client.getEntity(_importAwaiting, null, Utils.method(Hass, :_onReceiveImportGroup));
      return;
    }

    _startBuild();
  }

  // The response for the group the import waits for.
  (:fullmem)
  function _onReceiveImportGroup(err, data) {
    var context = data != null ? data[:context] : null;
    var id = context != null ? context[:resource] : null;

    // Not the response the import waits for: one to a request of an import
    // that has ended, or started over since. (An error without a context is
    // the immediate one of the request just made.)
    if (_importAwaiting == null || (id != null && !_importAwaiting.equals(id))) {
      return;
    }

    _importAwaiting = null;

    var ids = null;

    if (err == null) {
      var body = data[:body];

      if (body instanceof Lang.Dictionary && body["attributes"] instanceof Lang.Dictionary) {
        ids = body["attributes"]["entity_id"];
      }

      if (!(ids instanceof Lang.Array)) {
        if (_importNext == 0) {
          Utils.debugLog("Invalid entities data received", null, null);
          _failImport("Invalid\ngroup\nresponse");
          return;
        }

        // A nested group without a member list: one without members.
        ids = new [0];
      }
    } else {
      // (Every Error has a responseCode, null where there is none.)
      var code = err.responseCode;

      // A nested group that does not exist (404), or whose response this
      // watch cannot take (too large to be sent, or for the free heap):
      // asking again will not change that. It is left out, as if it were
      // not listed. Anything else ends the import.
      if (
        _importNext == 0
        || (code != 404 && code != Comm.NETWORK_RESPONSE_TOO_LARGE && code != Comm.NETWORK_RESPONSE_OUT_OF_MEMORY)
      ) {
        _failImport(err);
        return;
      }

      if (code != 404 && _importTooLarge == null) {
        _importTooLarge = _importGroups[_importNext];
      }

      _importMissing.add(_importGroups[_importNext]);
      ids = new [0];
    }

    _shareIds(ids, _importIds);

    // Groups among the members are fetched after those found before them,
    // each once. The imported group, listed again, is the first of them.
    for (var i = 0; i < ids.size(); i++) {
      var member = ids[i];

      if (member instanceof Lang.String && member.find("group.") == 0 && _importGroups.indexOf(member) < 0) {
        _importGroups.add(member);
        _importMembers.add(null);
      }
    }

    // The id list is all that is kept of the response.
    _importMembers[_importNext] = ids;
    _importNext++;

    Utils.logMem("import:parsed n", ids);

    _scheduleDeferred();
  }

  // Ends the import with `error` (an Error, or the message itself); the list
  // stays as it was, and gets the refresh of its states the import took the
  // place of (at launch) or cut short (see importEntities()) - one chain: a
  // chain whose response is still out goes on with all of the list. The
  // next launch tries the import again (see needsImport()).
  (:fullmem)
  function _failImport(error) {
    _endImport();
    App.getApp().viewController.removeLoader();
    App.getApp().viewController.showError(error);

    if (_canRefresh()) {
      if (_refreshActive) {
        _entitiesToRefresh.addAll(_entities);
      } else {
        refreshAllEntities(true);
      }
    }
  }

  // Drops what an import has fetched and built so far.
  (:fullmem)
  function _endImport() {
    _importGroups = null;
    _importMembers = null;
    _importMissing = null;
    _importTooLarge = null;
    _importIds = null;
    _importAwaiting = null;
    _buildList = null;
    _buildIds = null;
    _buildMembers = null;
  }

  // The groups are in: the build starts, against the list before it, whose
  // Entity objects it reuses by id (see _continueBuild()).
  (:fullmem)
  function _startBuild() {
    Utils.logMem("import:build:enter n", _importGroups);

    // The build looks ids up in the list it makes.
    _importIds = null;

    _buildList = new [0];
    _buildIds = new [0];
    _buildMembers = new [_importGroups.size()];
    _buildGroup = 0;
    _buildPos = 0;
    _buildRootCount = 0;
    _buildFull = false;

    _continueBuild();
  }

  // Takes the member ids, group by group in the order they were fetched:
  // an id seen for the first time gets its entity - the one of the list
  // before, or a new one - and the member ids of a nested group go into its
  // member list, as the entities' own id Strings, each once. The lookups
  // are native (Array.indexOf()); BUILD_STEP bounds a job.
  //
  // Left out: anything but a String, the imported group itself (listed by a
  // nested group: the root is no member of anything), and the nested groups
  // in _importMissing, and those the fetch did not get to (see
  // _advanceImport()): the commit counts these as not loaded. A group that
  // lists itself or a group around it keeps that member: the views leave
  // it out (see getGroupMembers()).
  //
  // From the free-heap floor on no entity is made any more. The ids are
  // still counted, for the "Low memory" message; a member list only takes
  // ids that have an entity.
  (:fullmem)
  function _continueBuild() {
    var budget = BUILD_STEP;
    var root = _importGroups[0];

    while (_buildGroup < _importNext) {
      var ids = _importMembers[_buildGroup];
      var members = _buildMembers[_buildGroup];

      while (_buildPos < ids.size()) {
        if (budget <= 0) {
          _scheduleDeferred();
          return;
        }

        var id = ids[_buildPos];
        _buildPos++;
        budget--;

        if (!(id instanceof Lang.String) || id.equals(root) || _importMissing.indexOf(id) >= 0) {
          continue;
        }

        var k = _buildIds.indexOf(id);

        if (k < 0) {
          // Not in _buildIds: they would put its ids out of step with the
          // list.
          if (_importGroups.indexOf(id) >= _importNext) {
            continue;
          }

          k = _buildIds.size();

          if (!_buildFull && Utils.freeMemory() < MIN_FREE_MEMORY) {
            _buildFull = true;
          }

          if (_buildFull) {
            _buildIds.add(id);
            continue;
          }

          // The list before stays as it is until the commit: getEntity()
          // finds its indexed entities where they were, and an external one
          // wherever a change of the "scenes" setting meanwhile put it
          // (loadScenesFromSettings()). An external entity is taken over as
          // well (see _commitImport()).
          var entity = getEntity(id);

          if (entity == null) {
            entity = new Entity({
              :id => id,
              :name => id,
              :state => null,
              :sensorClass => null
            });
            budget -= BUILD_NEW_ENTITY;
          }

          _buildList.add(entity);
          _buildIds.add(entity.getId());
        }

        if (members != null && k < _buildList.size()) {
          var member = _buildIds[k];

          if (members.indexOf(member) < 0) {
            members.add(member);
          }
        }
      }

      if (_buildGroup == 0) {
        _buildRootCount = _buildList.size();
      }

      // Done with this group: its response's ids can go.
      _importMembers[_buildGroup] = null;
      _buildGroup++;
      _buildPos = 0;

      if (_buildGroup < _importNext) {
        _buildMembers[_buildGroup] = new [0];
      }
    }

    if (budget < BUILD_STEP) {
      // The commit walks the list once more: in a job of its own.
      _scheduleDeferred();
      return;
    }

    _commitImport();
  }

  // The new list replaces the one before: every group gets its member list,
  // every entity its nested mark, and the refresh of all entities follows.
  (:fullmem)
  function _commitImport() {
    var list = _buildList;
    var ids = _buildIds;
    var count = list.size();
    // With the groups the fetch did not get to (see _continueBuild()).
    var total = ids.size() + _importGroups.size() - _importNext;
    var tooLarge = _importTooLarge;

    for (var g = 1; g < _importGroups.size(); g++) {
      var k = ids.indexOf(_importGroups[g]);

      if (k >= 0 && k < count) {
        list[k].setOptions(_buildMembers[g]);
      }
    }

    // Also takes an external entity of the "scenes" setting over, should
    // the group hold it.
    for (var i = 0; i < count; i++) {
      list[i].setNested(i >= _buildRootCount);
    }

    if (total > count) {
      ids = ids.slice(0, count);
    }

    _endImport();

    _entities = list;
    _ids = ids;

    Utils.logMem("import:build:done n", _entities);

    loadScenesFromSettings();

    // The list was just replaced, and the refresh chain of the one before
    // stopped (see importEntities()). Clear the guard so this refresh
    // always starts.
    _refreshActive = false;

    if (_canRefresh()) {
      refreshAllEntities(false);
    } else {
      // The connection went during the import: the deferred job finishes
      // (stores, takes the loader away) without a refresh, as on the 64 KB
      // tier (see _buildImportedEntities()).
      _scheduleDeferred();
    }

    if (total > count) {
      // Counted over all groups, every id once.
      Utils.debugLog("import: low memory, entities made: ", count, null);
      App.getApp().viewController.showError(
        "Low memory:\nonly " + count + " of " + total + "\nentities loaded"
      );
    } else if (tooLarge != null) {
      // Named: the bare "Group too large for this watch" of a failed
      // request reads as if the whole import had failed. Two lines: the
      // error view of an Instinct E cuts off a third.
      App.getApp().viewController.showError("Too large:\n" + tooLarge);
    }
  }

  function _onBatteryUpdate(err, data) {
      if (err != null) {
        Utils.debugLogError("Battery update error: ", err);
      }
  }

  function reportBatteryValue(entity_id) {
    client.reportBatteryValue(entity_id, Utils.method(Hass, :_onBatteryUpdate));
  }

  function onToggleEntityStateCompleted(error, data) {
    if (error != null) {
      App.getApp().viewController.removeLoaderImmediate();
      App.getApp().viewController.showError(error);
      return;
    }

    // Validate data structure
    if (data == null || data[:context] == null || data[:context][:entityId] == null) {
      Utils.debugLog("Invalid toggle entity response", null, null);
      App.getApp().viewController.removeLoader();
      return;
    }

    var entity = getEntity(data[:context][:entityId]);
    if (entity != null) {
      if (data[:context][:state] != null) {
        var newState = data[:context][:state];

        if (entity.getType() == Entity.TYPE_SCRIPT || entity.getType() == Entity.TYPE_BUTTON) {
          newState = Entity.STATE_OFF;
        }

        entity.setState(newState);

        storeEntities();
        Ui.requestUpdate();
      } else {
        refreshEntity(entity, Utils.method(Hass, :_refreshPendingEntities));
      }
    }

    App.getApp().viewController.removeLoader();

    // Check if we should exit after action
    if (Utils.getProperty("closeAfterAction", false)) {
      // Small delay before exiting to ensure UI updates are seen by user.
      // This used to start a brand-new Timer for every action - one of the
      // timers behind "Too Many Timers Error" (issue #101). Each exit reason
      // has a key of its own, so none replaces or cancels another.
      Scheduler.schedule(:exitAfterAction, Utils.method(Hass, :exitApplication), 2000);
    }
  }

  function exitApplication() {
    System.exit();
  }

  // select/input_select editing (Menu2 option picker) is :fullmem-only -
  // 64 KB widget devices (:lowmem, see monkey.jungle) show these entities
  // read-only, so these four functions are only reachable through it.
  (:fullmem)
  function onSelectOptionCompleted(error, data) {
    if (error != null) {
      App.getApp().viewController.removeLoaderImmediate();
      App.getApp().viewController.showError(error);
      return;
    }

    if (data == null || data[:context] == null || data[:context][:entityId] == null) {
      Utils.debugLog("Invalid select option response", null, null);
      App.getApp().viewController.removeLoader();
      return;
    }

    var entity = getEntity(data[:context][:entityId]);
    if (entity != null && data[:context][:extraParams] != null && data[:context][:extraParams]["option"] != null) {
      entity.setState(data[:context][:extraParams]["option"]);
      storeEntities();
      Ui.requestUpdate();
    }

    App.getApp().viewController.removeLoader();
  }

  (:fullmem)
  function selectOption(entity, option) {
    var params = { "option" => option };

    // No connection: offer to send it over Wi-Fi/LTE (see WifiLte.mc). The
    // question shows just the option, see WifiLte.offerService().
    if (WifiLte.shouldUse()) {
      WifiLte.offerService(entity, "select_option", params, "Selecting\n" + option, option);
      return;
    }

    App.getApp().viewController.showLoader("Selecting");

    client.callService(
      entity.getServiceDomain(),
      "select_option",
      entity.getId(),
      params,
      Utils.method(Hass, :onSelectOptionCompleted)
    );
  }

  // input_number/number editing (InputNumberEditView) is :fullmem-only -
  // same reasoning as select above.
  (:fullmem)
  function onSetInputNumberValueCompleted(error, data) {
    if (error != null) {
      App.getApp().viewController.removeLoaderImmediate();
      App.getApp().viewController.showError(error);
      return;
    }

    if (data == null || data[:context] == null || data[:context][:entityId] == null) {
      Utils.debugLog("Invalid set input number value response", null, null);
      App.getApp().viewController.removeLoader();
      return;
    }

    var entity = getEntity(data[:context][:entityId]);
    if (entity != null && data[:context][:extraParams] != null && data[:context][:extraParams]["value"] != null) {
      var value = data[:context][:extraParams]["value"];
      entity.setState(Utils.formatNumberForStep(value, entity.getStep()));
      storeEntities();
      Ui.requestUpdate();
    }

    App.getApp().viewController.removeLoader();
  }

  (:fullmem)
  function setInputNumberValue(entity, value) {
    var params = { "value" => value };

    // No connection: offer to send it over Wi-Fi/LTE (see WifiLte.mc). The
    // question shows just the value, see WifiLte.offerService().
    if (WifiLte.shouldUse()) {
      var text = Utils.formatNumberForStep(value, entity.getStep());

      WifiLte.offerService(entity, "set_value", params, "Setting " + entity.getRawName() + "\nto " + text, text);
      return;
    }

    App.getApp().viewController.showLoader("Setting");

    client.callService(
      entity.getServiceDomain(),
      "set_value",
      entity.getId(),
      params,
      Utils.method(Hass, :onSetInputNumberValueCompleted)
    );
  }

  // input_datetime/date/time/datetime editing (DateTimeEditView) is
  // :fullmem-only - same reasoning as select above. See DateTimeValue for
  // the formats and services.
  (:fullmem)
  function onSetDateTimeValueCompleted(error, data) {
    if (error != null) {
      App.getApp().viewController.removeLoaderImmediate();
      App.getApp().viewController.showError(error);
      return;
    }

    if (data == null || data[:context] == null || data[:context][:entityId] == null) {
      Utils.debugLog("Invalid set date/time value response", null, null);
      App.getApp().viewController.removeLoader();
      return;
    }

    var entity = getEntity(data[:context][:entityId]);
    var params = data[:context][:extraParams];

    if (entity != null && params != null) {
      // What Home Assistant now reports - for datetime.* the UTC form of
      // what was sent.
      var state = DateTimeValue.reportedState(entity, params);

      if (state != null) {
        entity.setState(state);
        storeEntities();
        Ui.requestUpdate();
      }
    }

    App.getApp().viewController.removeLoader();
  }

  // Sets a date/time entity to `fields` ([year, month, day, hour, minute],
  // the watch's local time - see DateTimeValue). `mode` is what the editor
  // showed; what is sent is what the entity holds now.
  (:fullmem)
  function setDateTimeValue(entity, fields, mode) {
    // A refresh while the editor was open can change what an
    // input_datetime holds (its state shows whether it has a date, a time
    // or both) - typically from "unknown", which opens with date and time,
    // to what it really has. If that is part of what was shown, just that
    // part is sent; sending a part the entity does not have would fail.
    // Should it need a part the editor did not show, what was entered does
    // not fit it, and nothing is sent - as LockConfirm.execute() refuses a
    // lock whose state changed.
    var current = DateTimeValue.modeOf(entity);

    if ((current & mode) != current) {
      App.getApp().viewController.showError("Entity changed,\nplease retry");
      return;
    }

    mode = current;

    var service = DateTimeValue.serviceName(entity);
    var params = DateTimeValue.serviceParams(entity, fields, mode);

    // No connection: offer to send it over Wi-Fi/LTE (see WifiLte.mc). The
    // question shows just the value, see WifiLte.offerService().
    if (WifiLte.shouldUse()) {
      var text = DateTimeValue.format(mode, fields);

      WifiLte.offerService(entity, service, params, "Setting " + entity.getRawName() + "\nto " + text, text);
      return;
    }

    App.getApp().viewController.showLoader("Setting");

    client.callService(
      entity.getServiceDomain(),
      service,
      entity.getId(),
      params,
      Utils.method(Hass, :onSetDateTimeValueCompleted)
    );
  }

  function toggleEntityState(entity) {
    var entityId = entity.getId();
    var currentState = entity.getState();
    var entityType = null;
    var action = null;
    var loadingText = "Loading";

    if (entity.getType() == Entity.TYPE_BINARY_SENSOR) {
        // binary_sensor cannot be set, only read
        return;
    }
    if (entity.getType() == Entity.TYPE_SENSOR) {
      // binary_sensor cannot be set, only read
      return;
    }
    if (entity.getType() == Entity.TYPE_SELECT || entity.getType() == Entity.TYPE_INPUT_NUMBER || entity.getType() == TYPE_DATETIME) {
      // handled via a dedicated menu / edit view, not a simple toggle
      return;
    }

    if (entity.getType() == Entity.TYPE_SCRIPT) {
      action = Client.ENTITY_ACTION_TURN_ON;
      loadingText = "Running";
    } else if (entity.getType() == Entity.TYPE_LOCK) {
      if (currentState == Entity.STATE_UNLOCKED) {
        action = Client.ENTITY_ACTION_LOCK;
        loadingText = "Locking";
      } else if (currentState == Entity.STATE_LOCKED) {
        action = Client.ENTITY_ACTION_UNLOCK;
        loadingText = "Unlocking";
      } else {
        // Locking, unlocking, jammed, open or unknown: no service fits.
        // Without an action Client.setEntityState() falls back to
        // lock/turn_on, which Home Assistant refuses (400) - via the phone,
        // or only after a whole Wi-Fi/LTE sync.
        App.getApp().viewController.showError("Lock is busy,\ntry again");
        return;
      }
    } else if (entity.getType() == Entity.TYPE_VALVE) {
      if (currentState == Entity.STATE_OPEN) {
        action = Client.ENTITY_ACTION_CLOSE;
        loadingText = "Closing";
      } else if (currentState == Entity.STATE_CLOSED) {
        action = Client.ENTITY_ACTION_OPEN;
        loadingText = "Opening";
      } else {
        // Opening, closing or unknown: valve/turn_on, see the lock above.
        App.getApp().viewController.showError("Valve is busy,\ntry again");
        return;
      }
    } else if (entity.getType() == Entity.TYPE_COVER) {
      action = Client.ENTITY_ACTION_COVER_TOGGLE;
      loadingText = "Toggling";
    } else if (entity.getType() == Entity.TYPE_BUTTON || entity.getType() == Entity.TYPE_INPUT_BUTTON) {
      action = Client.ENTITY_ACTION_PRESS;
      loadingText = "Pressing";
    } else {
      if (currentState == Entity.STATE_ON) {
        action = Client.ENTITY_ACTION_TURN_OFF;
        loadingText = "Turning off";
      } else if (currentState == Entity.STATE_OFF) {
        action = Client.ENTITY_ACTION_TURN_ON;
        loadingText = "Turning on";
      }
    }

    if (entity.getType() == Entity.TYPE_SCENE) {
      entityType = "scene";
      action = null;
    } else if (entity.getType() == Entity.TYPE_LIGHT) {
      entityType = "light";
    } else if (entity.getType() == Entity.TYPE_SWITCH) {
      entityType = "switch";
    } else if (entity.getType() == Entity.TYPE_VALVE) {
      entityType = "valve";
    } else if (entity.getType() == Entity.TYPE_AUTOMATION) {
      entityType = "automation";
    } else if (entity.getType() == Entity.TYPE_SCRIPT) {
      entityType = "script";
    } else if (entity.getType() == Entity.TYPE_LOCK) {
      entityType = "lock";
    } else if (entity.getType() == Entity.TYPE_COVER) {
      entityType = "cover";
    } else if (entity.getType() == Entity.TYPE_FAN) {
      entityType = "fan";
    } else if (entity.getType() == Entity.TYPE_INPUT_BOOLEAN) {
      entityType = "input_boolean";
    } else if (entity.getType() == Entity.TYPE_BUTTON) {
      entityType = "button";
    } else if (entity.getType() == Entity.TYPE_INPUT_BUTTON) {
      entityType = "input_button";
    }

    if (entityType == null) {
      // TYPE_UNKNOWN: there is no service to call, via the phone or over
      // Wi-Fi/LTE. Nor for TYPE_GROUP: a group is opened, not toggled.
      return;
    }

    // No connection: offer to send it over Wi-Fi/LTE instead (:fullmem, see
    // WifiLte.mc).
    if (_offerWifiLte(entity, entityType, action, loadingText)) {
      return;
    }

    App.getApp().viewController.showLoader(loadingText);

    client.setEntityState(entityId, entityType, action, Utils.method(Hass, :onToggleEntityStateCompleted));
  }

  // Returns true when the action was handed to a Wi-Fi/LTE prompt instead.
  (:fullmem)
  function _offerWifiLte(entity, entityType, action, loadingText) {
    if (!WifiLte.shouldUse()) {
      return false;
    }

    if (entity.getType() == Entity.TYPE_SCENE) {
      // Scenes fall through toggleEntityState() with the generic "Loading".
      loadingText = "Activating";
    }

    // "exit": "Close App after successful action" applies, as it does to a
    // toggle sent via the phone (onToggleEntityStateCompleted()) - and, as
    // there, not to a select option or number value (WifiLte.offerService()).
    var command = {
      "id" => entity.getId(),
      "domain" => entityType,
      "exit" => true
    };

    // null for scenes - see Client.setEntityState(). Left out rather than
    // stored as null.
    if (action != null) {
      command["action"] = action;
    }

    WifiLte.offer(command, loadingText + "\n" + entity.getRawName(), null);
    return true;
  }

  (:lowmem)
  function _offerWifiLte(entity, entityType, action, loadingText) {
    return false;
  }
}
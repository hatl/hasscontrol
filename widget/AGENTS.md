# Project Context
HassControl is a Connect IQ widget for Garmin devices that interfaces with Home Assistant, a popular open-source home automation platform. The app enables users to control their home automation entities (lights, switches, sensors, etc.) directly from their Garmin watch, making it easier to control their smart home without using a phone or voice assistant.

The widget supports various Home Assistant entity types and handles both OAuth and long-lived token authentication methods. It's designed to be battery-efficient and compatible with a range of Garmin devices.

# Code Structure - Core Modules
- `App.mc`: Main application entry point, handles initialization and view management
- `ViewController.mc`: Manages transitions between different views (EntityView, SceneView, etc.)
- `hass/Client.mc`: Handles API communication with Home Assistant
- `hass/Hass.mc`: Core module with entity management functionality - the entity list, its import (with nested groups on fullmem), its refresh chain and its storage (see Sync and Data Management)
- `hass/Entity.mc`: Entity class representing Home Assistant entities. On the 64 KB tier an entity has no icon and no device class (`_mIcon`, `_mDeviceClass` and their accessors are `:fullmem`): every member costs 12 bytes in every entity
- `hass/Constants.mc`: Constants for entity types, states, and errors
- `hass/OAuthClient.mc`: Handles OAuth authentication flow
- `hass/OauthCredentials.mc`: Manages storage and retrieval of authentication tokens
- `Scheduler.mc`: The app's only `Timer.Timer`; every delayed callback is a keyed job on it (see Performance Considerations)
- `ConnectionWait.mc` (fullmem): At launch without a direct connection (`WifiLte.hasDirectConnection()`: the phone, or on the `:directwifi` units - the Edge family, see `monkey.jungle` - a connected Wi-Fi), shows "Waiting for connection" and runs the startup requests once there is one; gives up after 3 minutes. No loader when Wi-Fi/LTE execution is usable or the initial view is `BaseView` (the widget-loop page on devices without glances, where a loader would block scrolling the loop) - the wait then runs quietly and still refreshes on connect. While a Wi-Fi/LTE sync is pending (`WifiLte.isSyncPending()`) it only reschedules itself. While the wait is pending, "Phone not connected" does not close the app (`HassControlApp.isWaitingForPhone()`, checked in `Error.initialize()`)
- `hass/WifiLte.mc` (fullmem): Wi-Fi/LTE execution - stores an action, starts a system sync (deferred off the Confirmation callback, `:wifiLteStart`), and `HassSyncDelegate` sends it from inside the sync. The stored command must never be sent by a later sync without a prompt: it is cleared when the sync is cancelled (`onStopSync()`), after `COMMAND_MAX_AGE` (60 s; also by the `:wifiLteExpire` watchdog) and at the next normal launch (`dropStaleCommand()`, from `HassControlApp.startStartupWork()`). `hasDirectConnection()` (the phone, or a connected Wi-Fi radio - but only on the units built with the `:directwifi` annotation in `monkey.jungle`, the Edge family; on watches Wi-Fi reads as connected during and just after a sync, so there only the phone counts, and `shouldUse()` is always false on `:directwifi` units) is what `Client.hasConnection()`, `Hass._canRefresh()` and `ConnectionWait` check; with one, Wi-Fi/LTE execution is not offered (`shouldUse()`)
- `Lock/LockConfirm.mc`, `Lock/LockConfirmView.mc`, `Lock/PinEntryView.mc` (fullmem): The optional yes/no question or wallet-style PIN before a lock is toggled. The question is a view of its own, not a `Ui.Confirmation`: there the select button confirms, so a double press of select on a lock toggled it. In `LockConfirmView` the focus starts on cancel, a tap only counts on a key, and a confirming input in the first half second is ignored (`LockConfirmDelegate.GUARD_MS`) - none of the three may go
- `hass/DateTimeValue.mc` (fullmem): The date/time entities' values - parses their states, formats the display text and the service parameters, and converts `datetime.*` between UTC and the watch's local time with its own integer arithmetic (`System.getClockTime().timeZoneOffset`, not `Time.Gregorian.moment()`)
- `Entities/DateTimeEditView.mc` (fullmem): The date/time editor (`DateTimeEditView` + `DateTimeEditDelegate`), laid out like `InputNumberEditView`: up/down step the active field (hold to repeat, `:fieldRepeat`), select moves to the next field and sends on the last, back moves to the previous field and cancels on the first
- `Entities/EntityListView.mc`, `Entities/EntityCardView.mc`: The entity view - `EntityListController` (what is listed), `EntityListDelegate`, `EntityCardView` and the fullmem `EntityListView`, which extends `EntityCardView` (controller, `onShow()`/`onHide()`, page bar, empty state) and draws its rows itself. Both styles take an entity's icon from `EntityCardView.getIconDrawable()` - one copy of each, as code takes room from entities on the 128 KB devices. A nested group (fullmem) is a sub-menu but not a view: the controller keeps the path of groups it is in (`_mPath`, `_mReturn`) and lists `Hass.getGroupMembers()`; nothing is pushed, so `Ui.switchToView()`, the menus' pops and the loader and error bookkeeping stay as they are, and a new controller (a view switched from the menu) starts at the root. `EntityListDelegate.onBack()` returns true inside a group (up one level), false at the root, where the system does what it always did - verified in the simulator with the back button, a swipe right and the control-bar arrow of the Edge units without a back key (LAP never reaches `onBack()`). For `LockConfirmDelegate.GUARD_MS` after entering or leaving a group, select and taps are ignored (`EntityListController.isSettling()`): without it a double tap on a group switched its first member - it may not go. Inside a group `EntityCardView.drawGroupHeader()` draws the name after a "‹" (made of lines: a device font need not have the glyph) above the card's icon, or in the list's top row at every index (the same spot must never go up once and toggle the next time), a bare "‹" where the name does not fit (large fonts, sub-window devices); a tap above its bottom (`getHeaderBottom()`) goes up, and so does select or a tap in an empty group: the Edge 1040, 1050 and Explore 2/3/3 Plus have no back key, the eTrex Touch no key at all

# Code Style Guidelines

## General
- Use Monkey C conventions and patterns
- Maintain consistent 2-space indentation
- Place opening braces on the same line as statements
- Use camelCase for variables and methods
- Prefix private/hidden variables with underscore (_variableName)
- Use class prefix for enums and constants (e.g., `HASS_STATE_ON`, `ERROR_NOT_AUTHORIZED`)
- `monkey.jungle` sets `base.sourcePath = source`: only `source/` is compiled. Code anywhere else in the project is not part of the build
- Never put a call into an argument of `Utils.logMem()`, `Utils.debugLog()` and their siblings - not even `list.size()`. Their release variants are empty, and the compiler drops a call to them only when the arguments are literals, variables or lookups; with a call inside, the whole call site stays in release builds, code and label string included. Pass the list itself: an Array is logged as its size
- Read settings with `Utils.getProperty(key, default)`, passing the default from `resources/properties.xml` - never `Properties.getValue()` directly: it throws `InvalidKeyException` for a key the stored settings do not have (after an app update that adds a setting, or with an older build's settings file in the simulator). `Properties.setValue()` is fine

## Classes and Modules
- Place class methods in Monkey C modules with clear responsibilities
- Use the `:glance` annotation for code that can run in Garmin's glance mode
- Initialize all instance variables in the constructor
- Follow established naming patterns for consistency

## Comments
- Add comments for complex logic or non-obvious behavior
- Use function header comments to explain purpose, parameters, and return values
- Include `// TODO:` comments for incomplete implementations
- Document any workarounds for Connect IQ platform limitations

# Entity Implementation

## Entity Types
HassControl supports the following entity types:
- `TYPE_LIGHT`: Lights (on/off only)
- `TYPE_SWITCH`: Switches (on/off only)
- `TYPE_COVER`: Cover entities (open/close)
- `TYPE_LOCK`: Lock entities (lock/unlock). Fullmem devices can put a yes/no question or a PIN in front of the toggle (`lockConfirmation` setting, `LockConfirm.request()` from `EntityListDelegate.handleExtendedEntityTypes()`).
- `TYPE_FAN`: Fan entities (on/off only)
- `TYPE_SCENE`: Scene activation
- `TYPE_SCRIPT`: Script activation
- `TYPE_AUTOMATION`: Automation toggle
- `TYPE_VALVE`: Valve entities (open/close)
- `TYPE_BINARY_SENSOR`: Read-only binary sensors
- `TYPE_INPUT_BOOLEAN`: Toggle boolean entities
- `TYPE_BUTTON`: Button entities that can be pressed
- `TYPE_INPUT_BUTTON`: Input button entities
- `TYPE_SENSOR`: Sensors with values (temperature, humidity, etc.)
- `TYPE_SELECT`: `select`/`input_select` entities (pick one of a list of options). Fullmem devices use a Menu2 picker. 64 KB widget devices (`:lowmem`, see `monkey.jungle`) show these read-only, the same as a plain sensor - no menu, no editing.
- `TYPE_INPUT_NUMBER`: `input_number`/`number` entities (numeric value with min/max/step). Fullmem devices use a dedicated edit view (`InputNumberEditView.mc`: select confirms, back cancels). 64 KB widget devices show these read-only too, same as `TYPE_SELECT`.
- `TYPE_DATETIME`: `input_datetime`/`date`/`time`/`datetime` entities (detected by id prefix, `input_datetime.` first). Fullmem devices use `DateTimeEditView.mc` and show `datetime.*` in local time; 64 KB widget devices show the state read-only, trimmed (`Entity.getDisplayValue()`), `datetime.*` in UTC. Whether an entity has a date, a time or both is derived, never stored (`DateTimeValue.modeOf()`): from the domain, and for `input_datetime` from its state string.
- `TYPE_GROUP`: an old-style group (`group.*`, a prefix test in the fullmem `Entity.detectExtendedType()`) listed in the imported group or in a nested one. Fullmem shows it as a sub-menu of its members (see `Entities/EntityListView.mc`); it is opened, never toggled (`Hass.toggleEntityState()` does nothing), and its name, `icon` and state come with the refresh like a light's. Its member ids live in `_mOptions` (`Entity.getMembers()`: the members' own id Strings, in Home Assistant's order; `[]` for an empty group, `null` for one never imported - see `Hass.needsImport()`), and the nested mark (`isNested()`: a member of nested groups only) shares `_mExt` (true: from the `scenes` setting, false: at the root, null: nested only) - a member of their own would cost 12 bytes in every entity. Ids, not Entity objects: Monkey C counts references, and two groups that contain each other would never be freed. The 64 KB tier has no groups: its import skips `group.*` members (no entity, no request), and one stored by 3.1.0 stays a `TYPE_UNKNOWN` there until the next import. Decided on measurements (Instinct 2X, release builds): a lean but working port of the sub-menus took 2282 bytes of code and data from that tier - 30 switches would have become 20, 28 entities of mixed types 18 - and importing the nested members into the one list instead took 613 (30 switches to 24). That port is not in the repository; before porting any of it, measure with `tools/simtest/capacity.py` on a 64 KB device (`--nested`, `--extra-groups`, `--expect`).

## Entity States
Entities can be in various states:
- Basic states: `STATE_ON`, `STATE_OFF`, `STATE_UNKNOWN`
- Lock states: `STATE_LOCKED`, `STATE_UNLOCKED`, `STATE_LOCKING`, `STATE_UNLOCKING`
- Cover states: `STATE_OPEN`, `STATE_CLOSED`, `STATE_OPENING`, `STATE_CLOSING`
- Sensor state: `STATE_SENSOR` (with associated value) — also used for `TYPE_SELECT`'s current option, `TYPE_INPUT_NUMBER`'s current numeric value and `TYPE_DATETIME`'s state string (shown through `Entity.getDisplayValue()`). On fullmem the value itself is stored in the state slot, so it survives a launch without the phone (`Entity.writeToStorage()`/`restoreValue()`); the 64 KB tier stores "unknown" there, as before

## Adding New Entity Types
When adding a new entity type:
1. Add type constants in `hass/Constants.mc` - appended to the enum, so that no existing value changes
2. Update entity identification in `Entity.initialize()`, or in `Entity.detectExtendedType()` (one variant per tier), which sees only the ids that none of the substring tests in `initialize()` caught - with a prefix test there (`find(...) == 0`)
3. Add appropriate drawable resources: the 60x60 PNG in `resources/drawables/` (and in `resources-palette` for the Venu Sq), and its SVG master in `resources-hires/drawables/`, then run `uv run tools/icons-render/render.py` - the screens of 320 px and more draw that larger version (see Performance Considerations)
4. Implement state handling in `toggleEntityState()` method in `hass/Hass.mc` - or, for a type that opens something instead (a picker, an editor, a sub-menu), in `EntityListDelegate.handleExtendedEntityTypes()`
5. Add icon handling in `EntityCardView.getIconDrawable()`, which both styles draw from (`fullmemOnlyIcon()` for an icon the 64 KB tier does without)
6. Add the type to the lists of `ViewController.getEntityView()`, `getEntitySceneView()` (and `getSceneView()`): `Hass.getEntitiesByTypes()` lists nothing else at the root

# Error Handling
- Use the established error object patterns (`Error`, `RequestError`, `OAuthError`)
- Always check for null values before accessing object properties
- Use try/catch blocks for operations that may fail
- Implement proper error display to the user with contextual information
- Handle network errors and authentication failures gracefully

# Performance Considerations
- Minimize API calls to preserve battery life (Garmin watches have limited battery)
- Cache entities and other data whenever possible using `App.Storage`
- Use timers judiciously to avoid excessive battery drain
- Never create a `Timer.Timer`: schedule a keyed job with `Scheduler.schedule(:key, method, ms)` and drop it with `Scheduler.cancel(:key)`. Connect IQ allows only a few running timers (3 by default) and throws "Too Many Timers Error" past that (issue #101); rescheduling a key moves its deadline instead of adding a timer
- Give every purpose its own key, as a key's last schedule replaces the job before it: the app exits are `:exitPhoneLost` (`Error.mc`), `:exitAfterAction` (`Hass.mc`) and `:exitAfterSync` (`WifiLte.mc`), so none replaces or cancels another
- A Wi-Fi/LTE sync (`startSync2()`) is documented to restart the app in sync mode, where `getInitialView()` never ran: code reachable from `HassSyncDelegate` must not assume views, `viewController` or a loaded entity list (see `WifiLte.prepare()`; `WifiLte.noteHeadless()` records `_headless` at every entry from the system, and `quiesce()` cancels the inactivity and exit jobs: then `onSyncFinished()` neither updates the UI nor schedules an exit or the inactivity timer - that process ends on its own). In practice the app can also stay alive under the sync screen: while `WifiLte.isSyncPending()`, no timed work may push views or start requests (`WifiLte.start()` cancels `:inactivity`, `:exitPhoneLost` and `:exitAfterAction`)
- Set appropriate refresh intervals for transitional states
- Clean up resources (especially timers) when views are hidden or app is closed
- A bitmap is loaded in one piece, and what it takes is up to the display: a 60x60 entity icon is about 1 kB on an Instinct, 3.7 kB at 8 bits per pixel, 7.3 kB in native 16-bit colour. `EntityCardView` loads one for every redraw. `Utils.measureIconCost()` measures that cost at launch, and `EntityCardView.drawIcon()` goes without an icon when one no longer fits - running out of memory there cannot be caught. `automaticPalette="false"` (native format, needed for the tint of `Dc.drawBitmap2()`) is what makes an icon that large on 16-bit displays: the Venu Sq, which cannot tint, gets the icons again without it from `resources-palette` (see `monkey.jungle`) - add a new entity icon there as well
- The entity icons are not 60x60 everywhere. On the screens whose smaller side is 320 px or more `monkey.jungle` adds `resources-hires`, which redefines every icon at the fenix 7X proportion (60 of 280 px): the compiler scales it to 68 px at 320 up to 103 px at 480. Its PNGs and `drawables.xml` are generated by `tools/icons-render/render.py` from the SVG masters next to them (`tools/icons/check.py` compares a master with its 60x60 PNG): a new icon needs its master there too, or it stays small on those screens. The card view centres the icon on its own size (`EntityCardView.drawIcon()`). The 3-row list keeps its 60 px layout: it draws a larger icon scaled back to 60 px (`Utils.drawIconScaled()`, `Dc.drawBitmap2` with an `AffineTransform`), and only where the device cannot scale (no `drawBitmap2`: Venu, Venu D, D2 Air, Montana 7xx) at its own size, with the text column moved over by the difference (`EntityListView.drawListRow()`). Such an icon takes 14 kB of heap on the Connect IQ 3 Venu, Venu D and D2 Air (83 px, 512 kB heap) and 32 kB on the Montana 7xx (103 px with an alpha channel, 1 MB), but 320 bytes on Connect IQ 4+, which keeps bitmaps in the graphics pool
- Do not replace a String an entity holds by an equal one (`Entity.setName()`, the sensor value in `setState()`): every refresh brings every name again as a new String, and swapping them leaves the free heap in pieces - whatever then needs a few kB in one piece (an icon, a stored record) fails with plenty still free
- The watchdog ends a callback - a `Scheduler` job, a web response, an `onUpdate()`, `getInitialView()` with everything it does - after a fixed number of bytecode instructions (`watchdogCount` in the simulator's device files): 120000 on 19 of the supported devices (16 of the 17 with 64 KB, and on fullmem the Forerunner 255/255S and the fenix 5X), 240000 on most. So on fullmem the stored list loads in steps (`Hass.loadStoredEntities()` -> `_loadStep()`, `LOAD_STEP` units of work, an entity `LOAD_ENTITY` of them, a member id one): the first inside `getInitialView()` - a flat list of up to 72 entities needs no other - and the rest in `:loadStep` jobs; the import builds in jobs too (`BUILD_STEP`). Until the last step is in (`Hass._loadNext != null`) nothing stores (the records behind the part that is in would be dropped), refreshes or imports, `loadScenesFromSettings()` waits, and `HassControlApp.runStartupWork()` is run by the last step (`Hass.deferStartupWork()`) - `needsImport()` would judge a part of the list. Anything new at launch, or anything that walks the list: check `_loadNext`, stay well inside 120000 instructions per callback for 250 entities - native lookups (`Array.indexOf()`, which compares Strings by their characters) instead of a lookup loop per entity (n^2/2 iterations tripped the watchdog from some 150 entities on), or the work split over `Scheduler` jobs - and prove it on fr255 (`fr_nested_long_list`, `fr_nested_long_list_release`)
- Prefer batch operations over multiple individual API calls

# UI Guidelines
- Support both touch and button-based navigation for different Garmin models
- Ensure text is readable on small watch screens (limit text length)
- Use appropriate icons from the `resources/drawables` folder
- Follow Garmin's UI patterns for consistency with the platform
- Support Garmin's glance mode for quick information display
- Implement proper loading indicators for network operations
- Lay a view out from the fonts, not from fractions of the screen alone: what a font takes of the screen differs by a factor of two between devices (`FONT_XTINY` is 26 of 240 pixels on a fenix 5 Plus, 19 on a fenix 6S), so two lines placed at fixed fractions touch on one device and drift apart on another. Take `dc.getFontHeight()` for the distance between lines and let the rest of the screen absorb the difference (`PinEntryView.drawWheel()`, `LockConfirmView.onUpdate()`)
- A number font's height says nothing about its digits: they fill all of it on a fenix 5 Plus and half of it on a fenix 6, and they are not centred in it either. Only the baseline is known (`Graphics.getFontAscent()`); anything drawn around a digit has to allow for the rest (the band in `PinEntryView.drawWheel()`)
- A change to a view of our own needs a look on more than one device: the 136 full-memory devices come in some 70 combinations of screen, input and fonts. `tools/simtest/explore.py` takes the screenshots - at least on a fenix 5 Plus (large fonts, no touch), an Instinct E (small screen with a sub-window), a Venu Sq 2 (the largest fonts, touch only), a fenix 7X and an Edge 1040
- The sub-menus' simulator tests are the `<device>_nested_*` scenarios (feature `nested groups`: `uv run run.py "nested groups"`) on all seven harness devices; the seventh, `instincte45mm` (128 KB, sub-window, release builds), runs only these. Go back as the user does with `Sim.back()` in `tools/simtest/ciqsim.py`: the back key where the device has one, on the Edge units without one a tap on the control bar's arrow (`CONTROL_BAR_BACK`, measured per device - LAP never reaches `onBack()`), else a swipe right
- Show a loader only through `ViewController.showLoader()` (or `showLoaderWithDelegate()` with a delegate whose `onBack` calls `dismissLoader()`, as `ConnectionWait` does): a loader the system pops on back by itself leaves `_loaderActive` set, and the next removal then pops another view
- A loader's delegate must never pop the loader on back: the system pops the `Ui.ProgressBar` by itself (verified in the simulator, even when `onBack()` returned true), so a pop of our own takes the view beneath as well. `LoaderDelegate` and `ConnectionWaitDelegate` only call `ViewController.loaderDismissedByBack()` and return false

# Authentication
- Support both OAuth and long-lived token authentication methods
- OAuth flow: Handle authorization, token retrieval, refresh, and expiration
- Long-lived token: Store securely and use for API requests
- Validate connectivity and settings before attempting API calls
- Store credentials securely using Garmin's storage API
- Handle token revocation and auth errors properly
- Support additional HTTP headers for advanced authentication scenarios

# Sync and Data Management
- Use efficient entity synchronization with Home Assistant
- On fullmem, `Hass.refreshAllEntities()` silently does nothing without a direct connection (`_canRefresh()`, `WifiLte.hasDirectConnection()`): callers must not rely on the refresh finishing or on it removing a loader (see `Hass._commitImport()`). Only `ConnectionWait` refreshes once the connection is back, and only at launch
- Support group-based entity import from Home Assistant
- On fullmem the import follows nested groups (`Hass.importEntities()`): the imported group, then every `group.*` member, breadth first, each group fetched once (`_importGroups`). Only the id Arrays of the responses are kept; the new list is built after the last one, in deferred jobs (`_continueBuild()`), reusing the old list's Entity objects by id. All or nothing: a failed request leaves the list in memory and in storage as it was, and gives it one refresh (`_failImport()`). The exceptions are left out and the import goes on: a nested group answering 404 (silently) or too large (`NETWORK_RESPONSE_TOO_LARGE`, `NETWORK_RESPONSE_OUT_OF_MEMORY`; the first one named after the commit, "Too large:" and its id), and the groups not fetched once the free heap reaches `MIN_FREE_MEMORY` in the fetch phase (counted in "Low memory: only N of M"). Without them one such group would fail every import, and after the update from 3.1.0 every launch would try again (`Hass.needsImport()`). While an import runs, `_canRefresh()` is false and the deferred job is the import's (`_runDeferred()`): the old list's refresh chain must neither advance it nor take its loader away, and a response for any group but `_importAwaiting` is ignored
- The list's order on fullmem: the imported group's members in its order, then the members of nested groups only (`Entity.isNested()`), then the external entities of the `scenes` setting. The refresh walks it in that order (the root level first), a stepped load opens the views on the root part, and `_commitImport()` sets the nested marks by position (`_buildRootCount`)
- `Hass._ids` holds the ids of `_entities` index for index, the entities' own id Strings - the imported entities only: the external ones `loadScenesFromSettings()` appends stay behind them and out of it. `getEntity()` takes the position of `_ids.indexOf(id)` and loops over the external ones only, and `_commitImport()` indexes the new list through `_buildIds` the same way: whatever adds to, removes from or reorders `_entities` keeps `_ids` in step, or lookups miss or hit the wrong entity
- `Hass.getEntitiesByTypes()` is the root listing: without the nested-only entities when `TYPE_GROUP` is among the types, flat when it is not - "Scenes" has no sub-menus, so it lists every scene, nested or not. Everything inside a group comes from `Hass.getGroupMembers(path)`: every supported type whatever the root view, without ids that have no entity, `TYPE_UNKNOWN` and the groups on `path` (the cycle guard); null once the path no longer leads to a group. Both run at every redraw on native lookups - ten per redraw still fit the fr255's budget with 248 entities, so nothing is cached
- Handle transitional states with appropriate refresh timers
- Store entities for offline access. The list is stored as records of a few entities each (`Hass.STORAGE_KEY`, `Hass.storeEntities()`), never as one value: `Application.Storage` serialises a value inside the app's heap, an Out Of Memory error cannot be caught, and a list of two dozen entities written at once ended every refresh on a 64 KB watch in a crash. A record names its slots per entity, so either tier reads what the other wrote: fullmem writes 11 (`Entity.STORED_FIELDS`: a group's member ids in slot 6, where a select keeps its options, the nested mark in slot 10) and reads 11, the 10 that 2.2.0 to 3.1.0 wrote (`STORED_FIELDS_V3`, all ten of them - the six-slot way would lose every select's options; a group from such a record counts as never imported) and 6 (`createFromV2Storage()`); the 64 KB tier reads the first six of any. A record also ends once it holds more than `Hass.STORE_MAX_LISTED` option and member strings: what a write needs grows with them, past `STORE_MIN_FREE` (the measurements are in its comment). When the stored form changes, teach the reader the old one (`Entity.createFromStorage()` for fewer slots, `Hass._migrateStoredEntities()` for an older key), delete old keys only after the new write went through, and test the upgrade (`CONTRIBUTING.md`; `f7_storage_upgrade`, `i2_storage_upgrade` from 2.3.0 and `f7_nested_upgrade_310`, `i2_nested_upgrade_310` from 3.1.0 with nested groups in the stored list, in `tools/simtest`)
- Two free-heap floors guard what cannot be caught: `Hass.MIN_FREE_MEMORY` before a request, an import step or a stored entity is added, and `Hass.STORE_MIN_FREE` before a write. A response callback runs while the parsed response is still in memory, so a check that fails there is repeated from the deferred job before the refresh gives up (`Hass._continueRefresh()`). Anything new that allocates in proportion to the entity list needs the same treatment - and a run of `tools/simtest/capacity.py` on a 64 KB device and on `instincte45mm` (128 KB with the full feature set): `--nested K` or `--extra-groups K` for lists with nested groups, `--expect root` for a build that leaves them out, as the 64 KB tier does
- Implement proper battery reporting to Home Assistant
- Cache entity states to minimize network traffic

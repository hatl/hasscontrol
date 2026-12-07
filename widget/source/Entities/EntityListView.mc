using Toybox.Application as App;
using Toybox.Math;
using Toybox.System;
using Toybox.WatchUi as Ui;
using Hass;
using Utils;

class EntityListController {
  hidden var _mEntities;
  hidden var _mTypes;
  hidden var _mIndex;
  // px height of one row in EntityListView's 3-row layout; null in card view.
  // The 64 KB tier has only the card view, and no use for it.
  (:fullmem)
  hidden var _mRowHeight;

  // A nested group (Hass.TYPE_GROUP) is a sub-menu, but not a view of its
  // own: this controller is "in" it and lists its members instead, and back
  // leaves it (EntityListDelegate.onBack()). Nothing is pushed, so the view
  // stack, the menus' pops and the loader bookkeeping stay as they are.
  //
  // _mPath: the ids of the groups it is in, outermost first - what
  // Hass.getGroupMembers() takes. _mReturn: per group the index to return
  // to in the list around it. Both null at the root.
  (:fullmem)
  hidden var _mPath;
  (:fullmem)
  hidden var _mReturn;
  // Counts every change of level, so that the views can show the page bar
  // on one: the index alone is 0 before and after entering a group from
  // the first row.
  (:fullmem)
  hidden var _mLevelChanges = 0;
  // Where the group header a view has drawn ends (px from the top), null
  // while it shows none: a tap above it goes back up (see
  // EntityListDelegate.onTap()). Set at every redraw, like _mRowHeight.
  (:fullmem)
  hidden var _mHeaderBottom;
  // System.getTimer() when an input last entered or left a group, see
  // isSettling().
  (:fullmem)
  hidden var _mLevelChangedAt;

  function initialize(types) {
    _mTypes = types;
    _mIndex = 0;

    refreshEntities();
  }

  // The members of the group the controller is in, or the root listing.
  // Runs at every redraw: Hass.getGroupMembers() looks its ids up natively,
  // a few dozen instructions per member.
  (:fullmem)
  function refreshEntities() {
    var entities = null;

    if (_mPath != null) {
      entities = Hass.getGroupMembers(_mPath);

      // An import has removed the group (or a group around it), or made it
      // something else: back to the root, at the row the outermost group
      // was entered from.
      if (entities == null) {
        _mIndex = _mReturn[0];
        _mPath = null;
        _mReturn = null;
        _mLevelChanges++;
      }
    }

    if (entities == null) {
      entities = _mTypes != null ? Hass.getEntitiesByTypes(_mTypes) : Hass.getEntities();
    }

    _mEntities = entities;

    // Ensure index is within valid bounds
    if (_mEntities.size() == 0) {
      _mIndex = 0;
    } else if (_mIndex >= _mEntities.size()) {
      _mIndex = _mEntities.size() - 1;
    } else if (_mIndex < 0) {
      _mIndex = 0;
    }
  }

  (:lowmem)
  function refreshEntities() {
    if (_mTypes != null) {
      _mEntities = Hass.getEntitiesByTypes(_mTypes);
    } else {
      _mEntities = Hass.getEntities();
    }

    // Ensure index is within valid bounds
    if (_mEntities.size() == 0) {
      _mIndex = 0;
    } else if (_mIndex >= _mEntities.size()) {
      _mIndex = _mEntities.size() - 1;
    } else if (_mIndex < 0) {
      _mIndex = 0;
    }
  }

  // Lists the members of `group` (an entity of the current list), from the
  // first one.
  (:fullmem)
  function enterGroup(group) {
    if (_mPath == null) {
      _mPath = [];
      _mReturn = [];
    }

    _mPath.add(group.getId());
    _mReturn.add(_mIndex);
    _mIndex = 0;
    _mLevelChanges++;
    _mLevelChangedAt = System.getTimer();
    refreshEntities();
  }

  // Goes up one level, to the row of the group just left: looked up by its
  // id, as an import may have changed the list around it meanwhile, else
  // the row it was entered from. Returns false at the root.
  (:fullmem)
  function leaveGroup() {
    if (_mPath == null) {
      return false;
    }

    var last = _mPath.size() - 1;
    var id = _mPath[last];

    _mIndex = _mReturn[last];

    if (last == 0) {
      _mPath = null;
      _mReturn = null;
    } else {
      _mPath = _mPath.slice(0, last);
      _mReturn = _mReturn.slice(0, last);
    }

    _mLevelChanges++;
    _mLevelChangedAt = System.getTimer();
    refreshEntities();

    for (var i = 0; i < _mEntities.size(); i++) {
      if (_mEntities[i].getId().equals(id)) {
        _mIndex = i;
        break;
      }
    }

    return true;
  }

  // The group the controller is in, null at the root.
  (:fullmem)
  function getGroup() {
    return _mPath == null ? null : Hass.getEntity(_mPath[_mPath.size() - 1]);
  }

  (:fullmem)
  function getLevelChanges() {
    return _mLevelChanges;
  }

  // Whether an input entered or left a group a moment ago: then a select or
  // a tap is the rest of a double tap or a double press, not meant for what
  // the screen shows now - the first member of the group just entered, or
  // the row of the group just left (which would open it again). This guard
  // must not go: without it a double tap on a group switched its first
  // member - a light, a scene, a lock - before the user had seen it. The
  // same time as the lock question's guard, for the same reason.
  (:fullmem)
  function isSettling() {
    return _mLevelChangedAt != null && System.getTimer() - _mLevelChangedAt < LockConfirmDelegate.GUARD_MS;
  }

  (:fullmem)
  function setHeaderBottom(bottom) {
    _mHeaderBottom = bottom;
  }

  (:fullmem)
  function getHeaderBottom() {
    return _mHeaderBottom;
  }

  function getCurrentEntity() {
    if (_mEntities.size() == 0) {
      return null;
    }

    return _mEntities[_mIndex];
  }

  function setIndex(index) {
    if (!(index instanceof Number)) {
      throw new Toybox.Lang.InvalidValueException("Index must be a number");
    }
    _mIndex = index;
  }

  function getIndex() {
    return _mIndex;
  }

  // Recorded by EntityListView.onUpdate() so the delegate can hit-test which
  // row a touch coordinate falls into. Stays null when using EntityCardView.
  (:fullmem)
  function setRowHeight(rowHeight) {
    _mRowHeight = rowHeight;
  }

  (:fullmem)
  function getRowHeight() {
    return _mRowHeight;
  }

  function getCount() {
    return _mEntities.size();
  }

  (:fullmem)
  function getEntityAt(index) {
    if (index < 0 || index >= _mEntities.size()) {
      return null;
    }
    return _mEntities[index];
  }

  function toggleEntity(entity) {
    Hass.toggleEntityState(entity);
  }
}

class EntityListDelegate extends Ui.BehaviorDelegate {
  hidden var _mController;

  function initialize(controller) {
    BehaviorDelegate.initialize();
    _mController = controller;
  }

  function onMenu() {
    App.getApp().resetInactivityTimer();
    App.getApp().menu.showRootMenu();

    return true;
  }

  // Toggles the entity currently shown at the center. Called from onKey()
  // (physical Enter button) and onTap() (touch) instead of onSelect() itself:
  // BehaviorDelegate only calls the InputDelegate-level function (onKey/onTap)
  // when the corresponding behavior function returns false, so onSelect()
  // must defer to them to learn whether the tap position matters.
  //
  // In an empty group select goes back up: the root's "No entity to toggle"
  // and its menu are about an empty list, not an empty group. Right after a
  // change of level it does nothing (EntityListController.isSettling()).
  (:fullmem)
  hidden function toggleCurrentEntity() {
    if (_mController.isSettling()) {
      return true;
    }

    App.getApp().resetInactivityTimer();
    var entity = _mController.getCurrentEntity();

    if (entity != null) {
      if (!handleExtendedEntityTypes(entity)) {
        _mController.toggleEntity(entity);
      }
    } else if (_mController.leaveGroup()) {
      Ui.requestUpdate();
    } else {
      App.getApp().menu.showRootMenu();
      App.getApp().viewController.showError("No entity to toggle,\nplease refresh group\nfrom settings");
    }

    return true;
  }

  (:lowmem)
  hidden function toggleCurrentEntity() {
    App.getApp().resetInactivityTimer();
    var entity = _mController.getCurrentEntity();

    if (entity != null) {
      if (!handleExtendedEntityTypes(entity)) {
        _mController.toggleEntity(entity);
      }
    } else {
      App.getApp().menu.showRootMenu();
      App.getApp().viewController.showError("No entity to toggle,\nplease refresh group\nfrom settings");
    }

    return true;
  }

  // Routes TYPE_SELECT/TYPE_INPUT_NUMBER/TYPE_DATETIME to their dedicated
  // menu/edit view, and TYPE_LOCK to its optional confirmation
  // (LockConfirm.request()). Returns true when handled (caller should not
  // also toggleEntity()). EntityCardView shares this delegate, so this
  // covers both entity view styles.
  //
  // Split out (rather than inlined in toggleCurrentEntity() above) so the
  // (:lowmem) variant below never references InputNumberEditView,
  // DateTimeEditView, LockConfirm or PinEntryView -
  // select/input_select/input_number/number and the date/time entities are
  // shown read-only on 64 KB widget devices (:lowmem, see monkey.jungle and
  // Entity.mc), and locks are toggled there without a confirmation, so this
  // is unreachable there, but the references still have to not exist for
  // the linker to actually drop InputNumberEditView.mc's and
  // DateTimeEditView.mc's classes, DateTimeValue and the Lock/ code from
  // that build.
  (:fullmem)
  hidden function handleExtendedEntityTypes(entity) {
    // A nested group is opened, not toggled: its members are listed in
    // its place (see EntityListController).
    if (entity.getType() == Hass.TYPE_GROUP) {
      _mController.enterGroup(entity);
      Ui.requestUpdate();
      return true;
    }
    if (entity.getType() == Hass.TYPE_SELECT) {
      App.getApp().menu.showSelectOptionMenu(entity);
      return true;
    }
    if (entity.getType() == Hass.TYPE_INPUT_NUMBER) {
      var editView = new InputNumberEditView(entity);
      Ui.pushView(editView, new InputNumberEditDelegate(entity, editView), Ui.SLIDE_IMMEDIATE);
      return true;
    }
    if (entity.getType() == Hass.TYPE_DATETIME) {
      var dateTimeView = new DateTimeEditView(entity);
      Ui.pushView(dateTimeView, new DateTimeEditDelegate(entity, dateTimeView), Ui.SLIDE_IMMEDIATE);
      return true;
    }
    // The optional yes/no question or PIN before a lock is locked/unlocked
    // (the "lockConfirmation" setting) - :fullmem only, like the above.
    if (entity.getType() == Hass.TYPE_LOCK && LockConfirm.request(entity)) {
      return true;
    }
    return false;
  }

  (:lowmem)
  hidden function handleExtendedEntityTypes(entity) {
    return false;
  }

  // Deferring to false lets BehaviorDelegate fall back to onKey() (physical
  // Enter button) or onTap() (touch) below, which is what actually toggles
  // the entity. Returning true here would suppress both of those calls.
  function onSelect() {
    return false;
  }

  function onKey(keyEvent) {
    if (keyEvent.getKey() == Ui.KEY_ENTER) {
      return toggleCurrentEntity();
    }
    return false;
  }

  function onHold(clickEvent) {
    App.getApp().resetInactivityTimer();
    // Handle long press gesture to open menu
    App.getApp().menu.showRootMenu();
    return true;
  }

  // Back inside a group goes up one level. At the root it is not handled,
  // so the system does what it always did: pop the view (to BaseView on
  // devices without glances) or leave the widget. Verified in the simulator
  // that returning true keeps the widget open with the back button (fenix
  // 7X, fenix 5 Plus), a swipe right (Venu Sq 2) and the back arrow of the
  // Edge's control bar. Not on the 64 KB tier, which has no groups.
  (:fullmem)
  function onBack() {
    if (_mController.leaveGroup()) {
      App.getApp().resetInactivityTimer();
      Ui.requestUpdate();
      return true;
    }

    return false;
  }

  function onNextPage() {
    App.getApp().resetInactivityTimer();
    var index = _mController.getIndex();
    var count = _mController.getCount();

    if (count == 0) {
      return true;
    }

    index += 1;

    if (index > count - 1) {
      index = 0;
    }

    _mController.setIndex(index);
    Ui.requestUpdate();

    return true;
  }

  function onPreviousPage() {
    App.getApp().resetInactivityTimer();
    var index = _mController.getIndex();
    var count = _mController.getCount();

    if (count == 0) {
      return true;
    }

    index -= 1;

    if (index < 0) {
      index = count - 1;
    }

    _mController.setIndex(index);
    Ui.requestUpdate();

    return true;
  }

  // Touch screen: explicit tap handler.
  // onSelect() returns false so BehaviorDelegate calls this InputDelegate-
  // level function instead, giving us the tap coordinates onSelect() lacks.
  //
  // In EntityListView's 3-row layout, a tap is routed to whichever row (the
  // previous, current, or next entity) it landed in: tapping the upper or
  // lower row brings that entity to the center and triggers it, same as
  // tapping the center row does. EntityCardView has no rows (getRowHeight()
  // is null there), so it always falls back to toggling the current entity.
  //
  // Inside a group, a tap on the header a view shows (the list's top row,
  // the line above the card's icon) goes back up: the Edge units and the
  // eTrex Touch have no back button, and a sub-menu must never be a dead
  // end. So does a tap anywhere in an empty group - the list's rows would
  // ignore one above or below the middle. Right after a change of level a
  // tap does nothing at all (EntityListController.isSettling()), so the
  // second tap of a double tap neither toggles nor goes up again.
  (:fullmem)
  function onTap(clickEvent) {
    if (_mController.isSettling()) {
      return true;
    }

    var y = clickEvent.getCoordinates()[1];
    var header = _mController.getHeaderBottom();

    if ((_mController.getCurrentEntity() == null || header != null && y < header) && _mController.leaveGroup()) {
      App.getApp().resetInactivityTimer();
      Ui.requestUpdate();
      return true;
    }

    var rowHeight = _mController.getRowHeight();
    if (rowHeight == null || rowHeight <= 0) {
      return toggleCurrentEntity();
    }

    var row = (y / rowHeight).toNumber();
    if (row < 0) { row = 0; }
    if (row > 2) { row = 2; }

    if (row == 1) {
      return toggleCurrentEntity();
    }

    var index = _mController.getIndex() + (row == 0 ? -1 : 1);
    if (_mController.getEntityAt(index) == null) {
      return true; // Tapped an empty row (no previous/next entity); ignore.
    }

    _mController.setIndex(index);
    Ui.requestUpdate();

    return toggleCurrentEntity();
  }

  // The 64 KB tier has only the card view, which has no rows: a tap
  // toggles the entity shown.
  (:lowmem)
  function onTap(clickEvent) {
    return toggleCurrentEntity();
  }

  // Touch screen: explicit swipe handler.
  // BehaviorDelegate's onNextPage/onPreviousPage are not always triggered by
  // swipe gestures on touch-only watches — the raw onSwipe event is fired
  // instead.  We map UP→next entity and DOWN→previous entity here.
  // LEFT/RIGHT return false so the system handles widget navigation normally.
  function onSwipe(swipeEvent) {
    App.getApp().resetInactivityTimer();
    var dir = swipeEvent.getDirection();
    if (dir == Ui.SWIPE_UP) {
      return onNextPage();
    }
    if (dir == Ui.SWIPE_DOWN) {
      return onPreviousPage();
    }
    return false;
  }
}

// The 3-row list style. Excluded on 64 KB widget devices (see monkey.jungle);
// those build only EntityCardView, which is what "useListView" defaults to.
//
// An EntityCardView with rows instead of the card: it takes the card's
// controller, its onShow()/onHide(), the page bar and when to show it, and
// draws everything else itself (onUpdate()). Both used to carry the same
// copies of those; one copy is code that a 128 kB device has room for
// entities in.
(:fullmem)
class EntityListView extends EntityCardView {
  hidden var _mIconCache; // entityId => { :drawable, :type, :state, :sensorClass, :icon, :deviceClass, :mode }
  hidden var _mIconScale; // AffineTransform that draws a large icon at 60 px, made once; see drawListRow()

  function initialize(controller) {
    EntityCardView.initialize(controller);
    _mIconCache = {};
    _mIconScale = null;
  }

  // Returns true for one-shot trigger types that have no meaningful on/off state.
  hidden function isTriggerType(entity) {
    var type = entity.getType();
    return type == Hass.TYPE_SCENE
        || type == Hass.TYPE_SCRIPT
        || type == Hass.TYPE_BUTTON
        || type == Hass.TYPE_INPUT_BUTTON;
  }

  // Returns the left-accent-bar color that communicates the entity state at a glance.
  // Matches Garmin's native color language: green = active, orange = transitional,
  // blue = sensor read-only, purple = trigger, gray = inactive.
  hidden function getAccentColor(entity) {
    var state = entity.getState();

    if (isTriggerType(entity)) {
      return 0x8844FF; // purple — one-shot trigger
    }
    if (state == Hass.STATE_SENSOR) {
      return 0x00AAFF; // blue — read-only sensor value
    }
    if (state == Hass.STATE_ON
        || state == Hass.STATE_OPEN
        || state == Hass.STATE_UNLOCKED) {
      return 0x00CC00; // green — active / open
    }
    if (state == Hass.STATE_LOCKING
        || state == Hass.STATE_UNLOCKING
        || state == Hass.STATE_OPENING
        || state == Hass.STATE_CLOSING) {
      return 0xFF8800; // orange — transitional
    }
    return 0x444444; // dark gray — inactive / off / closed / locked
  }

  // Returns the human-readable state label shown below the entity name.
  // Returns null/empty for trigger types (scenes, scripts, buttons).
  hidden function getStateText(entity) {
    if (isTriggerType(entity)) {
      return "";
    }
    var state = entity.getState();
    if (state == Hass.STATE_ON) { return "On"; }
    if (state == Hass.STATE_OFF) { return "Off"; }
    if (state == Hass.STATE_LOCKED) { return "Locked"; }
    if (state == Hass.STATE_UNLOCKED) { return "Unlocked"; }
    if (state == Hass.STATE_LOCKING) { return "Locking..."; }
    if (state == Hass.STATE_UNLOCKING) { return "Unlocking..."; }
    if (state == Hass.STATE_OPEN) { return "Open"; }
    if (state == Hass.STATE_CLOSED) { return "Closed"; }
    if (state == Hass.STATE_OPENING) { return "Opening..."; }
    if (state == Hass.STATE_CLOSING) { return "Closing..."; }
    if (state == Hass.STATE_SENSOR) {
      // Sensor value is appended after "\n" inside getName()
      var nameStr = entity.getName();
      var nlIdx = nameStr.find("\n");
      if (nlIdx != null) {
        return nameStr.substring(nlIdx + 1, nameStr.length());
      }
    }
    return "";
  }

  // Returns the color used to render the state label text.
  hidden function getStateTextColor(entity, isSelected, bgColor) {
    var state = entity.getState();
    if (state == Hass.STATE_ON
        || state == Hass.STATE_OPEN
        || state == Hass.STATE_UNLOCKED) {
      return 0x00CC00; // green — active
    }
    if (state == Hass.STATE_LOCKING
        || state == Hass.STATE_UNLOCKING
        || state == Hass.STATE_OPENING
        || state == Hass.STATE_CLOSING) {
      return 0xFF8800; // orange — transitional
    }
    if (state == Hass.STATE_SENSOR) {
      return 0x88CCFF; // light blue — sensor value
    }
    // Off / closed / locked
    return isSelected ? 0xAAAAAA : 0x666666;
  }

  // Counts the number of display lines in a (possibly wrapped) text string.
  hidden function countTextLines(text) {
    if (text == null) { return 0; }
    var lines = 1;
    var chars = text.toCharArray();
    for (var i = 0; i < chars.size(); i++) {
      if (chars[i].equals('\n')) { lines++; }
    }
    return lines;
  }

  // Null-safe string equality helper for the icon cache. Monkey C's != on
  // Strings compares references, not content, so use .equals() when both are
  // non-null and treat null/!null as different.
  hidden function strEq(a, b) {
    if (a == null && b == null) { return true; }
    if (a == null || b == null) { return false; }
    return a.equals(b);
  }

  // Loads (or validates) icons for the three currently visible rows and stores
  // them in _mIconCache keyed by entity ID.  Entries for entities that have
  // scrolled out of view are evicted so memory stays bounded to 3 bitmaps.
  hidden function updateIconCache() {
    var currentIndex = _mController.getIndex();
    var count        = _mController.getCount();
    var visibleIds   = {};

    for (var i = 0; i < 3; i++) {
      var entityIndex = currentIndex - 1 + i;
      if (entityIndex < 0 || entityIndex >= count) { continue; }
      var entity = _mController.getEntityAt(entityIndex);
      if (entity == null) { continue; }

      var id          = entity.getId();
      var type        = entity.getType();
      var state       = entity.getState();
      var sensorClass = entity.getSensorClass();
      var icon        = entity.getIcon();
      var deviceClass = entity.getDeviceClass();
      // A date/time entity's icon follows its mode, which an
      // input_datetime's state can change without its state changing
      // (STATE_SENSOR either way) - e.g. from "unknown" to a date.
      var mode        = type == Hass.TYPE_DATETIME ? DateTimeValue.modeOf(entity) : null;
      visibleIds[id]  = true;

      var cached = _mIconCache[id];
      if (cached == null
          || cached[:type]        != type
          || cached[:state]       != state
          || cached[:sensorClass] != sensorClass
          || !strEq(cached[:icon], icon)
          || !strEq(cached[:deviceClass], deviceClass)
          || cached[:mode]        != mode) {
        _mIconCache[id] = {
          :drawable    => getIconDrawable(entity),
          :type        => type,
          :state       => state,
          :sensorClass => sensorClass,
          :icon        => icon,
          :deviceClass => deviceClass,
          :mode        => mode
        };
      }
    }

    // Evict stale entries — keeps peak memory to exactly 3 bitmaps
    var keys = _mIconCache.keys();
    for (var k = 0; k < keys.size(); k++) {
      if (!visibleIds.hasKey(keys[k])) {
        _mIconCache.remove(keys[k]);
      }
    }
  }

  // Returns the cached drawable for entity, falling back to a fresh load if the
  // cache was somehow missed (should not happen in normal onUpdate flow).
  hidden function getCachedIconDrawable(entity) {
    var cached = _mIconCache[entity.getId()];
    if (cached != null) {
      return cached[:drawable];
    }
    return getIconDrawable(entity);
  }

  // Draws one list row following the Garmin native lightweight pattern.
  //
  // Layout (left → right):
  //   [leftMargin — clears page-bar] [4 px bar*] [8 px gap] [icon] [6 px gap] [text]
  //   * bar only drawn on the selected row
  //
  // Spacing: each row has an internal vPad that leaves dead-black space near
  // the row boundary.  Two adjacent rows therefore share 2×vPad of gap without
  // any explicit gap calculation in onUpdate:
  //
  //   row 0:  content  [ 0+vPad … rowH-vPad ]   ← vPad px of black above/below
  //   row 1:  content  [ rowH+vPad … 2rowH-vPad ]
  //   visual gap between them = 2 × vPad px
  //
  // leftMargin clears the page-bar indicator drawn on the left edge:
  //   • Round screen:       arc inner edge ≈ 15 px  → leftMargin 20 (5 px gap)
  //   • Rectangular screen: barX(15)+barWidth(10)=25 → leftMargin 30 (5 px gap)
  //
  // Text readability: tries FONT_TINY first (up to 2 wrapped lines), then falls
  // back to FONT_XTINY — hard-truncates only as a last resort.
  //
  // Scenes / scripts / buttons show no state text (one-shot triggers).
  hidden function drawListRow(dc, entity, rowY, rowHeight, isSelected, vw) {
    // ── Layout constants ─────────────────────────────────────────────────────
    var leftMargin = Utils.isRectangularScreen() ? 40 : 30; //Done some more margin for better looking
    var vPad    = 12;  // vertical inset → 2×vPad gap between adjacent rows
    var barW    = 4;   // bar width (at its narrowest, bottom)
    var barSkew = 15;  // top edge shifts right by this many px, creating the "/" angle
    var iconX   = leftMargin + barW + barSkew + 4; // 4 px clearance after bar's widest point

    // The row is laid out for a 60 px icon. The screens of 320 px and more
    // have larger ones (resources-hires, see monkey.jungle), made for the
    // card view; here they are scaled back to 60 px at draw time, so the list
    // stays as it was. A device without Dc.drawBitmap2 cannot scale (among
    // those screens the Venu, Venu D, D2 Air and Montana 7xx): it draws the
    // icon at its own size, and the text starts that much further right.
    // The transform is made from the first large icon: all of them have the
    // same size, as resources-hires scales every one by the same factor.
    var drawable = getCachedIconDrawable(entity);
    var iconW   = drawable.getWidth();
    var scale   = null;
    if (iconW > 60 && Utils.supportsDrawBitmap2(dc)) {
      if (_mIconScale == null) {
        var f = 60.0 / iconW;
        _mIconScale = new Graphics.AffineTransform();
        _mIconScale.scale(f, f);
      }
      scale = _mIconScale;
      iconW = 60;
    }
    var textX   = iconX + iconW + 6;
    var textMaxW = vw - textX - 5;
    var stateFont = Graphics.FONT_XTINY;
    var lineGap   = 2;
    var stateFontH = dc.getFontHeight(stateFont);

    // Content area inset by vPad top and bottom
    var cY = rowY + vPad;
    var cH = rowHeight - 2 * vPad;

    // ── Background (selected row only) ───────────────────────────────────────
    var bgColor = isSelected ? 0x0E0E2A : Graphics.COLOR_BLACK;
    if (isSelected) {
      dc.setColor(bgColor, bgColor);
      dc.fillRectangle(leftMargin, cY, vw - leftMargin, cH);
    }

    // ── Accent bar — angled parallelogram (/ shape), selected row only ──────
    if (isSelected) {
      var accentColor = getAccentColor(entity);
      dc.setColor(accentColor, accentColor);
      dc.fillPolygon([
        [leftMargin + barSkew,        cY + 3     ],
        [leftMargin + barW + barSkew, cY + 3     ],
        [leftMargin + barW,           cY + cH - 3],
        [leftMargin,                  cY + cH - 3]
      ]);
    }

    // ── Icon (vertically centered) ────────────────────────────────────────────
    // On small screens the icon may be taller than the padded content area;
    // fall back to centering within the full row height in that case. (The
    // icons are square: the drawn width is the drawn height.)
    var iconY = iconW <= cH
      ? cY + (cH - iconW) / 2
      : rowY + (rowHeight - iconW) / 2;
    Utils.drawIconScaled(dc, iconX, iconY, drawable, Utils.getIconTintColor(entity), scale);

    // ── Build text block ─────────────────────────────────────────────────────
    // Strip the "\n<sensor value>" suffix that getName() appends for sensors.
    var rawName = entity.getName();
    var nlIdx = rawName.find("\n");
    if (nlIdx != null) {
      rawName = rawName.substring(0, nlIdx);
    }

    var stateStr   = getStateText(entity);
    var hasState   = stateStr != null && !stateStr.equals("");

    // Try FONT_TINY first (preferred size, up to 2 lines).
    // If the text doesn't fit without truncation, shrink to FONT_XTINY.
    // Only hard-truncate as a last resort, so long names wrap gracefully.
    var titleFonts  = [Graphics.FONT_TINY, Graphics.FONT_XTINY];
    var titleFont   = titleFonts[0];
    var titleFontH  = dc.getFontHeight(titleFont);
    var fittedTitle = null;

    for (var fi = 0; fi < titleFonts.size(); fi++) {
      titleFont  = titleFonts[fi];
      titleFontH = dc.getFontHeight(titleFont);
      var maxTitleH = hasState ? (titleFontH * 2 + 2) : (cH - 8);
      // truncate=false → returns null when text doesn't fit; try smaller font next
      var candidate = Graphics.fitTextToArea(rawName, titleFont, textMaxW, maxTitleH, false);
      if (candidate != null) {
        fittedTitle = candidate;
        break;
      }
    }

    if (fittedTitle == null) {
      // Last resort: FONT_XTINY with hard truncation
      titleFont  = Graphics.FONT_XTINY;
      titleFontH = dc.getFontHeight(titleFont);
      var maxTitleH = hasState ? (titleFontH * 2 + 2) : (cH - 8);
      fittedTitle = Graphics.fitTextToArea(rawName, titleFont, textMaxW, maxTitleH, true);
      if (fittedTitle == null) { fittedTitle = rawName; }
    }

    var titleLines  = countTextLines(fittedTitle);
    var titleBlockH = titleLines * titleFontH;

    // Total text block height
    var totalH = titleBlockH + (hasState ? lineGap + stateFontH : 0);

    // Vertically center the whole text block inside the content area.
    var blockY = cY + (cH - totalH) / 2;

    // ── Draw title ─────────────────────────────────────────────────────────────
    // Selected: bright white.  Adjacent: dimmed so the selected row pops.
    var titleColor = isSelected ? Graphics.COLOR_WHITE : 0xAAAAAA;
    dc.setColor(titleColor, bgColor);
    dc.drawText(textX, blockY, titleFont, fittedTitle, Graphics.TEXT_JUSTIFY_LEFT);

    // ── Draw state text (not shown for trigger-type entities) ──────────────────
    if (hasState) {
      var stateColor = getStateTextColor(entity, isSelected, bgColor);
      dc.setColor(stateColor, bgColor);
      dc.drawText(textX, blockY + titleBlockH + lineGap, stateFont, stateStr, Graphics.TEXT_JUSTIFY_LEFT);
    }

    // A group opens: a ">" at the right end of its row, level with its
    // state line - or with the name, for a group whose state is neither on
    // nor off - on a round screen at the edge where that line is. Only where
    // it clears the text of that line: it never takes width from the name.
    if (entity.getType() == Hass.TYPE_GROUP) {
      var arm = stateFontH / 4;
      var cy = hasState ? blockY + titleBlockH + lineGap + stateFontH / 2 : rowY + rowHeight / 2;
      var r = vw / 2;
      var cx = (Utils.isRectangularScreen() ? vw : r + Math.sqrt(r * r - (cy - r) * (cy - r)).toNumber()) - 10 - arm;
      var used = hasState
        ? dc.getTextWidthInPixels(stateStr, stateFont)
        : (titleLines == 1 ? dc.getTextWidthInPixels(fittedTitle, titleFont) : textMaxW);

      if (cx - 6 >= textX + used) {
        dc.setColor(titleColor, bgColor);
        dc.setPenWidth(2);
        dc.drawLine(cx, cy - arm, cx + arm, cy);
        dc.drawLine(cx + arm, cy, cx, cy + arm);
        dc.setPenWidth(1);
      }
    }
  }

  function onUpdate(dc) {
    View.onUpdate(dc);

    _mController.refreshEntities();

    dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
    dc.clear();

    var count = _mController.getCount();
    var group = _mController.getGroup();
    var header = null;

    if (count == 0) {
      var top = EntityCardView.drawEmptyState(dc, group == null ? Ui.loadResource(Rez.Strings.NoEntities) : "Empty group");
      _mController.setHeaderBottom(group != null ? EntityCardView.drawGroupHeader(dc, group, top) : null);
      return;
    }

    shouldShowBar();
    updateIconCache();

    var vh = dc.getHeight();
    var vw = dc.getWidth();
    var currentIndex = _mController.getIndex();
    var visibleRows = 3;
    var rowHeight = vh / visibleRows;
    _mController.setRowHeight(rowHeight);

    // In a group the top row is its header, whichever member is selected,
    // and the member above is not shown: a tap there goes up (see
    // EntityListDelegate.onTap()), and the same spot must never go up once
    // and toggle a member the next time.
    if (group != null) {
      header = EntityCardView.drawGroupHeader(dc, group, rowHeight);
    }
    _mController.setHeaderBottom(header);

    for (var i = header == null ? 0 : 1; i < visibleRows; i++) {
      var entityIndex = currentIndex - 1 + i;
      if (entityIndex < 0 || entityIndex >= count) {
        continue;
      }
      var entity = _mController.getEntityAt(entityIndex);
      if (entity == null) { continue; }
      drawListRow(dc, entity, i * rowHeight, rowHeight, entityIndex == currentIndex, vw);
    }

    if (_mShowBar) {
      drawPageBar(dc);
    }

    Utils.logMem("list:onUpdate icons", _mIconCache);
  }
}
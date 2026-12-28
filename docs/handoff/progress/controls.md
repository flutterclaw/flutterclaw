# Controls of fc_design
State: all slices done (buttons, choices, fields, rows, swipe, menus, sheets, dialogs, notices, pickers, orb, feedback).
- Galleries: test/controls/*_gallery_test.dart, pictures in build/shots/controls, looked at in all basic and hard looks.
- Behavior tests: buttons, toggles, fields, lists, swipe, menu, sheet, dialogs, notice, orb (_test.dart).
- Last fixes: spinner of Android with less motion, names of controls merge into one node for screen readers,
  names of icon buttons and remove buttons of chips, Escape in the drawn iOS alert, width of short chips,
  arrows in RTL on iOS (foundation/icons.dart, FcIconView).
Open: check on real devices (system dialogs of iOS are only tested through a mocked channel).

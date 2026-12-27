/// What agents can do with this phone.
///
/// The app implements `Phone` with the functions of the system. The agents that
/// live here use it through tools; agents on other machines borrow it, as far as
/// the user allows.
library;

export 'src/consent/borrower.dart';
export 'src/consent/lending_request.dart';
export 'src/consent/lending_rules.dart';
export 'src/phone/ability.dart';
export 'src/phone/body.dart';
export 'src/phone/clock_app.dart';
export 'src/phone/everyday.dart';
export 'src/phone/papers.dart';
export 'src/phone/personal.dart';
export 'src/phone/phone.dart';
export 'src/phone/phone_error.dart';
export 'src/phone/pictures.dart';
export 'src/phone/place.dart';
export 'src/phone/screen_control.dart';
export 'src/phone/web_view.dart';

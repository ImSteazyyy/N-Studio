/// Text tokens of a widget text layer. A token is a name in braces, for
/// example "{HH}:{mm}" or "{ddd} {d}". Unknown braces are kept as written.
///
/// Time: HH 00-23, H 0-23, hh 01-12, h 1-12, mm, ss, a AM/PM.
/// Date: ddd Mon, dddd Monday, d 1, dd 01, MMM Jan, MMMM January, M 1, MM 01,
/// yyyy 2026, yy 26. Battery: bat, the charge in percent.
/// Day and month names are English in both the Dart preview and the Kotlin
/// renderer, so the two always match.
///
/// The same token list lives in CustomWidget.kt (checked by
/// test/custom_widget_parity_test.dart).
library;

const List<String> kCwTokens = [
  'HH', 'H', 'hh', 'h', 'mm', 'ss', 'a',
  'ddd', 'dddd', 'd', 'dd', 'MMM', 'MMMM', 'M', 'MM', 'yyyy', 'yy',
  'bat',
];

const List<String> _weekdayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const List<String> _weekdayLong = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
];
const List<String> _monthShort = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const List<String> _monthLong = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
  'September', 'October', 'November', 'December',
];

String _two(int v) => v.toString().padLeft(2, '0');

final RegExp _tokenRe = RegExp(r'\{([A-Za-z]+)\}');

/// Replaces every known token in [template] with its value for [now].
/// [battery] is the charge in percent (0-100). HH and H are the 24-hour clock,
/// hh and h the 12-hour one: the template chooses, not the device setting.
String cwFormat(String template, DateTime now, {int battery = 0}) {
  return template.replaceAllMapped(_tokenRe, (m) {
    final value = _value(m.group(1)!, now, battery);
    return value ?? m.group(0)!;
  });
}

String? _value(String token, DateTime now, int battery) {
  final h12 = now.hour % 12 == 0 ? 12 : now.hour % 12;
  final wd = now.weekday - 1;
  final mo = now.month - 1;
  switch (token) {
    case 'HH':
      return _two(now.hour);
    case 'H':
      return now.hour.toString();
    case 'hh':
      return _two(h12);
    case 'h':
      return h12.toString();
    case 'mm':
      return _two(now.minute);
    case 'ss':
      return _two(now.second);
    case 'a':
      return now.hour < 12 ? 'AM' : 'PM';
    case 'ddd':
      return _weekdayShort[wd];
    case 'dddd':
      return _weekdayLong[wd];
    case 'd':
      return now.day.toString();
    case 'dd':
      return _two(now.day);
    case 'MMM':
      return _monthShort[mo];
    case 'MMMM':
      return _monthLong[mo];
    case 'M':
      return now.month.toString();
    case 'MM':
      return _two(now.month);
    case 'yyyy':
      return now.year.toString();
    case 'yy':
      return _two(now.year % 100);
    case 'bat':
      return battery.clamp(0, 100).toString();
  }
  return null;
}

/// True when [template] shows the clock, so the widget must refresh every minute.
bool cwHasTimeTokens(String template) => _tokenRe.allMatches(template).any(
  (m) => const {'HH', 'H', 'hh', 'h', 'mm', 'ss', 'a'}.contains(m.group(1)),
);

/// True when [template] shows the battery charge.
bool cwHasBatteryToken(String template) =>
    _tokenRe.allMatches(template).any((m) => m.group(1) == 'bat');

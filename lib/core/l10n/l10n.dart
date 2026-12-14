import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

/// Lightweight bilingual strings. Arabic is the primary UI language; English
/// is supported by passing both forms inline at the call site, which keeps
/// each string next to the widget that shows it.
extension L10n on BuildContext {
  bool get isArabic => Localizations.localeOf(this).languageCode == 'ar';

  /// Picks the string for the current locale.
  String t(String ar, String en) => isArabic ? ar : en;

  /// "5 من 7" / "5 of 7". Never "5 / 7", which reads backwards in RTL.
  String ofCount(int a, int b) => isArabic ? '$a من $b' : '$a of $b';

  String pageLabel(int oneBased) =>
      isArabic ? 'صفحة $oneBased' : 'Page $oneBased';

  String pagesCount(int n) =>
      isArabic ? _arPages(n) : (n == 1 ? '1 page' : '$n pages');

  String formatDate(DateTime d) =>
      DateFormat.yMMMd(Localizations.localeOf(this).toLanguageTag()).format(d);

  String formatDayMonth(DateTime d) =>
      DateFormat.MMMd(Localizations.localeOf(this).toLanguageTag()).format(d);

  String formatMonth(DateTime d) =>
      DateFormat.yMMMM(Localizations.localeOf(this).toLanguageTag()).format(d);

  String formatWeekdayShort(DateTime d) =>
      DateFormat.E(Localizations.localeOf(this).toLanguageTag()).format(d);

  /// Short relative time for "last opened".
  String relativeTime(DateTime when, DateTime now) {
    final d = now.difference(when);
    if (d.inMinutes < 1) return t('الآن', 'just now');
    if (d.inHours < 1) {
      return t('قبل ${d.inMinutes} د', '${d.inMinutes} min ago');
    }
    if (d.inDays < 1) return t('قبل ${d.inHours} س', '${d.inHours} h ago');
    if (d.inDays < 7) {
      return t('قبل ${_arDays(d.inDays)}', '${d.inDays} d ago');
    }
    return formatDate(when);
  }

  String durationLabel(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (h > 0) return t('$h س $m د', '${h}h ${m}m');
    return t('$m د', '${m}m');
  }
}

String _arPages(int n) {
  if (n == 1) return 'صفحة واحدة';
  if (n == 2) return 'صفحتان';
  if (n >= 3 && n <= 10) return '$n صفحات';
  return '$n صفحة';
}

String _arDays(int n) {
  if (n == 1) return 'يوم';
  if (n == 2) return 'يومين';
  if (n >= 3 && n <= 10) return '$n أيام';
  return '$n يوماً';
}

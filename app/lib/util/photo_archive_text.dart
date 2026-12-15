import 'package:localsend_app/gen/strings.g.dart';

String photoArchiveText(String english, String chinese) => LocaleSettings.currentLocale.languageCode == 'zh' ? chinese : english;

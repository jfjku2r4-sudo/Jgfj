import 'package:flutter/widgets.dart';

/// هل اللغة الحالية عربية؟ (يسجّل اعتماد الودجت على اللغة فيُعاد بناؤه عند تغييرها)
bool isAr(BuildContext c) => Localizations.localeOf(c).languageCode == 'ar';

/// يرجع النص العربي أو الإنجليزي حسب لغة التطبيق.
String tr(BuildContext c, String ar, String en) => isAr(c) ? ar : en;

/// أسئلة الأمان لاسترجاع كلمة المرور: [عربي, إنجليزي]
const List<List<String>> kSecurityQuestions = [
  ['ما اسم أول مدرسة التحقت بها؟', 'What was the name of your first school?'],
  ['ما اسم أفضل صديق لك في الطفولة؟', "What was your childhood best friend's name?"],
  ['في أي مدينة وُلدت أمك؟', 'In which city was your mother born?'],
  ['ما هو طعامك المفضل؟', 'What is your favorite food?'],
  ['ما اسم أول حيوان أليف لك؟', "What was your first pet's name?"],
];

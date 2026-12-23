# معمارية وَصلة

نسخة 4 · 2026-12-22 · متوافق عليها لبدء التنفيذ (الفيتشر 1).

## الصورة الكبيرة

```
   الماك (Swift / SwiftUI)                    الموبايل (Flutter + Kotlin)
  +------------------------+   TCP + TLS 1.3  +------------------------+
  |  Wasla (menu bar)      | <--------------> |  Wasla + خدمة خلفية    |
  |  scrcpy + adb          | <---- adb -----> |  Wireless debugging    |
  +------------------------+   نفس الواي فاي   +------------------------+
```

## تقسيم الكود

| الفولدر | فيه إيه |
| --- | --- |
| `mac/` | تطبيق SwiftUI، ومنطق الاتصال منفصل عن الواجهة |
| `mobile/` | تطبيق Flutter (الواجهة بـ Dart)، والكود النيتف بـ Kotlin جوه `mobile/android/` |
| `protocol/` | وصف الرسائل وأمثلة اختبار لازم الطرفين يعدّوا عليها |

## تقسيم الشغل على الموبايل
| الطبقة | مسؤولة عن |
| --- | --- |
| Flutter (Dart) | كل الشاشات: الربط ومسح الـ QR، الحالة، الأذونات، تقدم الملفات، الإعدادات |
| Kotlin (نيتف) | خدمة الخلفية والاتصال و TLS، قراءة الإشعارات، زرار الحافظة، استقبال "مشاركة"، الحفظ في Downloads |

الاتنين بيتكلموا بـ platform channels. الاتصال عايش في Kotlin علشان يفضل شغال والواجهة مقفولة، وده شرط F1. يعني جزء مش صغير من تطبيق الموبايل هيبقى Kotlin.

البديل: الاتصال بـ Dart جوه خدمة خلفية (مثلًا [flutter_foreground_task](https://pub.dev/packages/flutter_foreground_task)). Kotlin أقل، بس طبقة زيادة بين النظام والاتصال، والإشعارات لازم توصلها من Kotlin برضه.

## الربط (أول مرة)
1. الماك يعرض QR فيه بصمة شهادته وعنوانه وكود مؤقت.
2. الموبايل يمسحه ويتصل ويتأكد من البصمة.
3. الموبايل يبعت الكود وبصمته، والاتنين يحفظوا بعض. أي جهاز تاني بيترفض.

## الاتصال
- الماك بيستنى، ويعلن عن `_wasla._tcp` بـ Bonjour. الموبايل بيدوّر ويتصل، ولو فشل يجرّب آخر عنوان معروف.
- TLS 1.3، وكل طرف بيتأكد من شهادة التاني.
- كل رسالة لها طول ونوع وبيانات (JSON). فيه نبضة دورية لاكتشاف الانقطاع.
- الملفات على اتصال منفصل، مع SHA-256 واستكمال بعد التوقف. التفاصيل في `protocol/PROTOCOL.md`.
- على الماك السحب على أيقونة وَصلة في شريط القوائم أو جوه الشباك بتاعها. الملف الواصل بيتحفظ في Downloads.
- على الموبايل: Foreground service بإشعار دائم، واستثناء من توفير البطارية.

## المميزات

| الميزة | على الماك | على الموبايل |
| --- | --- | --- |
| الملفات | سحب وإفلات، حفظ في Downloads | "مشاركة"، حفظ في Downloads |
| تصفّح الملفات | شباك رئيسي (SwiftUI) | `MANAGE_EXTERNAL_STORAGE`، ومنطق المسارات في Kotlin (`core`)، وطلبات `fs_*` على اتصال التحكم |
| الحافظة | يراقب التغيير ويبعت | يكتب تلقائي، ويبعت بزرار في الإعدادات السريعة |
| الإشعارات | إشعارات macOS الأصلية (UserNotifications) بزرارين: Reply وDismiss | NotificationListenerService وRemoteInput، واختيار التطبيقات من شاشة Flutter |
| الشاشة | زرار "Show phone screen" يفتح شباك في وَصلة | Developer options ثم Wireless debugging |

## مميزات النسخة 5
كل ميزة في ملف لوحده على الطرفين، ورسايلها JSON على اتصال التحكم (`protocol/PROTOCOL.md`).

| الميزة | على الماك | على الموبايل |
| --- | --- | --- |
| الحافظة | يراقب NSPasteboard (ويتجاهل كلمات السر) | يكتب مباشرة، ويقرأ من Activity شفافة بعد ضغطة |
| الشاشة | `adb` (mDNS) ثم `scrcpy-server` | Wireless debugging |
| البطارية / فين موبايلي | كارت وإشعار | `ACTION_BATTERY_CHANGED`، وصوت على قناة المنبّه |
| اللينكات | AppleScript للمتصفح، `NSWorkspace` للفتح | إشعار يفتح اللينك (أندرويد بيمنع الفتح من الخلفية) |
| ميديا الموبايل | أزرار | `MediaSessionManager` (بإذن الإشعارات الموجود) |
| الصور | شبكة صور، والتنزيل بـ `fs_get` | MediaStore و"All files access" |
| سكانر | ملف PDF عادي في Downloads | ML Kit Document Scanner (على الجهاز، محتاج Google Play services) |
| ريموت | AppleScript للصوت، وCGEvent للأسهم (إذن Accessibility) | أزرار |
| المكالمات | إشعار بزرارين | إشعار المكالمة من NotificationListener، و`TelecomManager.endCall` |

## مميزات F16–F19
| الميزة | على الماك | على الموبايل |
| --- | --- | --- |
| SMS | قسم Messages | `content://sms` و`SmsManager`، وإذن READ_SMS وSEND_SMS وREAD_CONTACTS |
| الشاشة وتطبيق في شباك | محرك Swift جوه وَصلة يكلّم `scrcpy-server` (في `mac/vendor/scrcpy`)، ويعرض H.264 بـ AVFoundation | Wireless debugging |
| أيقونات التطبيقات | قسم Phone apps يطلبها على دفعات ويحفظها في Application Support | `PackageManager`، رسايل `app_icons` و`app_icon` على اتصال التحكم |
| Finder | سيرفر WebDAV على 127.0.0.1 بيترجم لـ `fs_*` | رسايل كتابة جديدة تحت نفس بوابة File browsing |
| الكاميرا والمايك | نفس المحرك (`video_source=camera`). الكاميرا كجهاز في الماك: Camera Extension (`wasla-camera`) جوه التطبيق. التطبيق يفك H.264 ويبعت الفريمات 1280×720 لـ sink stream، والإضافة تطلعها على source stream. محتاجة توقيع بحساب مدفوع، ومن غيره البناء العادي بيطلع من غيرها. المايك: درايفر صوت (AudioServerPlugIn) في `mac/MicDriver`، بيتحط في `/Library/Audio/Plug-Ins/HAL` بصلاحية أدمن. التطبيق يشغّل صوت الموبايل على مخرج الجهاز، والبرامج تسجّله من مدخله. المايك جلسة scrcpy لوحدها (`video=false`) غير جلسة الكاميرا، وبيحتفظ بربع ثانية صوت احتياطي عشان تأخير الواي فاي ما يقطّعهوش. مؤقت الكاميرا والمايك `LiveTimer` في WaslaCore، والسؤال إشعار macOS بأزرار (category `live`) | Wireless debugging، أندرويد 12+ |

## مميزات F33–F40
| الميزة | على الماك | على الموبايل |
| --- | --- | --- |
| سجل المكالمات وجهات الاتصال | قسم Calls وقسم Contacts | `CallLog` و`ContactsContract`، و`TelecomManager.placeCall` (أذونات READ_CALL_LOG وCALL_PHONE وREAD_CONTACTS) |
| رسايل مجدولة | تحديد المعاد وعرض القايمة | القايمة محفوظة على الموبايل، و`AlarmManager` بمعاد مظبوط (USE_EXACT_ALARM)، وبتتعاد بعد الريستارت |
| ردود جاهزة | محفوظة على الماك | مفيش |
| استكمال النقل | طابور الإرسال محفوظ على الديسك | موجود من F2 (queue.json وملفات `.part`) |
| سجل النقل | `history.json` | مفيش |
| صور أصغر | ImageIO قبل الإرسال | `ImageDecoder` من شباك "مشاركة" ومن Photos |
| تعديل ملف | نسخة شغل محلية، ومحرر نص جوه وَصلة أو تطبيق الماك | كتابة في ملف مؤقت، تأكيد SHA-256، مقارنة النسخة الأصلية، وبعدين استبدال |

## مميزات F24 وF52
| الميزة | على الماك | على الموبايل |
| --- | --- | --- |
| كود التحقق | رسالة `otp` تتحط في NSPasteboard بعلامة `org.nspasteboard.ConcealedType`، وإشعار | مراقبة `content://sms` (إذن READ_SMS الموجود)، والإشعارات اللي أندرويد ما خباش نصها. استخراج الكود في `core/Otp.kt`، والكود بس هو اللي بيتبعت |
| كليك يمين | macOS Service (`NSServices` في Info.plist)، من غير extension ولا تسجيل جديد في حساب المطوّر | مفيش |

أندرويد 17 بيأخّر رسايل الأكواد 3 ساعات عن التطبيقات اللي `targetSdk` بتاعها 37 أو أعلى. علشان كده Wasla لازم يفضل على 36.

## الواجهة (نسخة 3 من التصميم)
- الماك: `NavigationSplitView` و`Table` و`Form` والـ toolbar من SwiftUI. الشباك الرئيسي `NSWindow` والـ toolbar بيتوصل بيه بـ `sceneBridgingOptions`. Settings شباك `NSTabViewController` لوحده. شريط القوائم `NSMenu`. صفحة Camera بتعرض نفس فريمات شباك الكاميرا.
- الموبايل: Flutter بـ Material 3. أيقونات قايمة تطبيقات الإشعارات بترجع من `PackageManager` على قناة `dev.wasla/notifications`.

## القرارات

| القرار | المقترح | البديل | السبب | الحالة |
| --- | --- | --- | --- | --- |
| تطبيق الموبايل | Flutter + Kotlin للأجزاء النيتف | Kotlin بالكامل | Flutter متسطب عند محمد | متفق عليه |
| تطبيق الماك | Swift / SwiftUI | Flutter | شريط القوائم والإشعارات والشكل أصلي | متفق عليه |
| مكان الاتصال على الموبايل | خدمة Kotlin | Dart جوه خدمة خلفية | الثبات | متفق عليه |
| البروتوكول | TCP + TLS برسائل بسيطة | HTTP/WebSocket، gRPC، QUIC | أقل مكتبات، ومناسب لجهازين | متفق عليه |
| الأساس | من الصفر + محرك scrcpy | تعديل KDE Connect | ما نورثش تصميمه ونقص نسخة الماك | متفق عليه |
| الشاشة | scrcpy في شباكه أولًا | شباك وَصلة يستقبل الفيديو، أو MediaProjection من تطبيقنا | أسرع تنفيذ بأداء وتحكم كاملين | متفق عليه |

الشاشة اتنقلت جوه وَصلة (2026-12-22): بروتوكول scrcpy داخلي وبيتغير بين الإصدارات، فنسخة السيرفر متثبتة (5.2)، والمحرك معزول في `WaslaCore/Scrcpy*.swift`.

## قيود ومخاطر

| القيد | بيعتمد على |
| --- | --- |
| قراءة الحافظة في الخلفية ممنوعة، فالإرسال من الموبايل بضغطة | أندرويد 10+ |
| Wireless debugging مطلوب للشاشة اللاسلكية | أندرويد 11+ |
| ممكن يتقفل بعد الريستارت | موديل الموبايل |
| إذن الإشعارات لتطبيق من APK محتاج "السماح بالإعدادات المقيّدة" | أندرويد 13+ |
| مفيش طريقة لتطبيق عادي ينقل صوت المكالمة للماك، فالاتصال من الماك بيتكلم من الموبايل | أندرويد |
| Android/data وAndroid/obb مقفولين حتى مع All files access | أندرويد 11+ |
| محتوى أكواد OTP ممكن يظهر مخفي (محتاج تجربة companion device) | أندرويد 15+ |
| إذن الشبكة المحلية ACCESS_LOCAL_NETWORK | أندرويد 17 |
| النظام ممكن يقفل خدمة الخلفية | Samsung: التطبيق لازم يتستثنى من Sleeping apps وتوفير البطارية |
| Auto Blocker بيمنع تسطيب APK من بره المتاجر وأوامر USB، وممكن يحتاج يتقفل وقت التسطيب والتجربة | Samsung One UI 6.1.1+ |

## مصادر
- https://developer.android.com/about/versions/10/privacy/changes
- https://developer.android.google.cn/about/versions/15/behavior-changes-all
- https://developer.android.com/privacy-and-security/local-network-permission
- https://raw.githubusercontent.com/Genymobile/scrcpy/master/doc/develop.md
- https://www.samsung.com/ae/support/mobile-devices/protect-your-galaxy-device-with-the-new-auto-blocker-feature/

# وَصلة (Wasla)

تطبيق ماك (SwiftUI) وتطبيق أندرويد (Flutter): ملفات، حافظة، إشعارات، وعرض شاشة الموبايل والتحكم فيها. من غير سيرفر خارجي.

**الحالة:** الفيتشر 1 (الربط) تحت التنفيذ.

- [المتطلبات](docs/REQUIREMENTS.md)
- [المعمارية](docs/ARCHITECTURE.md)
- [البروتوكول](protocol/PROTOCOL.md)

## تشغيل وتجربة (F1)

### الماك
```bash
cd mac && bash scripts/build-app.sh && open build/Wasla.app
```
أول مرة وافق على طلب "الشبكة المحلية" (Local Network).

### الموبايل
1. على سامسونج: Settings ثم Security and privacy ثم Auto Blocker، واقفله مؤقتًا لو شغال.
2. فعّل Developer options (اضغط 7 مرات على Build number) وبعدين USB debugging، ووصّل الكابل ووافق على الرسالة.
3. `adb install -r dist/Wasla.apk`
4. افتح Wasla، واعمل Scan للـ QR اللي في أيقونة وَصلة في شريط القوائم.
5. اضغط "Allow background connection"، وضيف Wasla في Never sleeping apps.

### الاختبار
الحالة لازم تبقى Connected على الجهازين، وترجع لوحدها بعد: قفل وفتح الواي فاي على الموبايل، وسكون الماك وصحيانه.

### الإشعارات (F4)
1. على الموبايل: من Wasla اضغط "Allow notification access" وفعّل Wasla. لو أندرويد منعه: App info ثم القايمة ثم "Allow restricted settings".
2. على الماك: وافق على إشعارات Wasla أول مرة.
3. ابعت لنفسك رسالة: لازم تظهر على الماك، وترد عليها أو تمسحها من هناك. ولو مسحتها من الموبايل تختفي من الماك.
4. تقفل أي تطبيق من "Choose apps" على الموبايل.

### تصفّح الملفات (F6)
1. على الموبايل: من Home اضغط "Allow access" وفعّل All files access لـ Wasla.
2. على الماك: من أيقونة وَصلة اضغط "Browse phone files".
3. افتح فولدر، نزّل ملف أو فولدر (بيروح Downloads)، وارفع ملف أو اسحبه جوه الفولدر المفتوح.
4. من Settings على الموبايل تقدر تقفل "File browsing".

### المميزات الجديدة
- **الحافظة:** من الماك تلقائي. من الموبايل: "Send clipboard to Mac"، أو زرار Quick Settings.
- **شاشة الموبايل:** محتاجة adb وWireless debugging، وزرارها "Show phone screen" على الماك. بتفتح في شباك من وَصلة نفسها، وكمان تطبيقات الموبايل (Phone apps) والكاميرا (Camera).
- **اللينكات:** "Send browser page to phone" على الماك (وافق على التحكم في المتصفح أول مرة). ومن الموبايل: Share ثم Wasla.
- **الصور:** قسم Photos على الماك. النقل التلقائي من Settings على الموبايل.
- **سكانر وريموت:** من Home على الموبايل. تقليب السلايدات محتاج إذن Accessibility للماك.
- **المكالمات:** اضغط "Allow" في كارت "Calls on your Mac" على الموبايل.

### مميزات 33–40
- **المكالمات وجهات الاتصال:** على الموبايل اضغط "Allow" في كارت "Calls and contacts on your Mac". على الماك: قسم Calls وقسم Contacts.
- **رسايل مجدولة:** في Messages على الماك زرار الساعة جنب Send. تشوفها وتلغيها من الماك أو من Home على الموبايل.
- **ردود جاهزة:** تتعدل من Settings على الماك.
- **سجل النقل:** Transfers ثم History.
- **الصور:** الماك بيسألك قبل الإرسال، والموبايل بيسأل في "مشاركة"، وفي Photos فيه اختيار حجم التنزيل.
- **تعديل ملف:** في Phone files اختار ملف واضغط Edit.

### اختبارات الكود
```bash
cd mac && swift test
cd mobile && flutter test && (cd android && ./gradlew :app:testDebugUnitTest)
```

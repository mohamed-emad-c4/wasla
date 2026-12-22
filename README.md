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

### اختبارات الكود
```bash
cd mac && swift test
cd mobile && flutter test && (cd android && ./gradlew :app:testDebugUnitTest)
```

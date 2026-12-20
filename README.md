# سمر

منصة تواصل: محادثات، غرف عامة بصوت مباشر، مجموعات خاصة، متجر وكوينز وهدايا، قصص ومنشورات، ودعم فني.

- `backend/`: الخادم (Node.js، Express، MongoDB، Redis، Socket.IO)
- `admin-dashboard/`: لوحة الإدارة (Next.js)
- `mobile-app/`: التطبيق (Flutter)
- `docs/ARCHITECTURE.md`: التصميم والقرارات

## البدء السريع على Windows

1. ثبّت [Node.js 22](https://nodejs.org) و[Docker Desktop](https://docker.com) وافتح Docker.
2. `1-setup.bat`: يثبت كل شيء، ويصنع الأسرار، ويملأ المتجر، وينشئ حسابي المارشنت والأدمن.
3. `2-start.bat`: يشغل الخادم ولوحة الإدارة.
4. `3-run-app.bat`: يشغل التطبيق على هاتف موصول أو محاكي. يحتاج [Flutter](https://docs.flutter.dev/get-started).

**تحديث نسخة تعمل عندك:** فك الملف الجديد فوق المجلد القديم. ملف `backend\.env` لا يتغير. ثم من `backend`: ‏`npm install` و`npm run seed:catalog` (يضيف المنتجات والهدايا والشارات الجديدة ولا يغيّر الموجود). ومن `mobile-app`: ‏`flutter pub get` و`dart run tool/setup_platforms.dart` (يضيف جزء العمل في الخلفية لمجلد `android`). حساباتك وبياناتك تبقى كما هي، ما عدا رسائل المجموعات الأقدم من 15 يومًا: يحذفها الخادم نهائيًا عند أول تشغيل. من يريد القديم يأخذ نسخة من قاعدة البيانات أولًا. المدة تتغير بعد ذلك من إعدادات اللوحة، و0 يعني الاحتفاظ بها.

الأقسام التالية تشرح الخطوات نفسها يدويًا.

## الألعاب والدعوات (جديد في الإصدار ٥)

**الألعاب:** داخل أي غرفة اضغط 🎮. سبع ألعاب بحركة كاملة: المسابقة، لودو، دومينو، كلمة السر، أربعة في صف، سباق الحساب، ومسرح المواهب. والتحديات بين غرفتين من نفس القائمة. منشئ الغرفة يوقف الألعاب أو يسمح بها. الأسئلة والكلمات من اللوحة: المتجر والكتالوج.

**الشرح:** من يكتب `help` لحساب `samar.merchant` يصله شرح البرنامج وكل لعبة. النصوص من اللوحة: شرح help. إذا لم تكن قد أنشأت الحساب فشغّل `npm run accounts`.

**رابط التحميل:** شغّل `4-make-apk.bat` واكتب عنوان الخادم، فيصنع ملف التطبيق ويضعه في `backend/downloads`. ثم من اللوحة: الإعدادات ← روابط الدعوة، اكتب العنوان نفسه. كل مستخدم له رابطه من حسابي ← ادعُ أصدقاءك. عنوان مثل `http://192.168.1.14:4000` يعمل داخل شبكتك فقط؛ لكل الناس تحتاج خادمًا منشورًا على الإنترنت بـ https.

**متوقف حتى تشغّله من الإعدادات:** أرباح منشئي الغرف والتحويل المالي (راجع الجانب القانوني أولًا)، والتعارف الصوتي (يحتاج LiveKit).

## 1. الخادم

تحتاج Node.js 22 وDocker.

```bash
docker compose up -d                     # MongoDB وRedis
cd backend
npm install
npm run setup                            # يصنع .env وأسراره، أو يضيف الإعدادات الناقصة
npm run seed:catalog                     # منتجات وهدايا وباقات وتصنيفات للبداية
npm run accounts                         # حسابا المارشنت والأدمن، أو كلمتا سر جديدتان لهما
npm run dev
```

الخادم على `http://localhost:4000`، والتوثيق على `http://localhost:4000/docs`.

الاختبارات: `npm test`. تعمل على قاعدة منفصلة اسمها `samar_test`، وتمسح محتواها.

## 2. لوحة الإدارة

```bash
cd admin-dashboard
npm install
cp .env.example .env.local
npm run dev                              # http://localhost:3000
```

**حسابا الفريق:** `npm run accounts` يعرض كلمتي السر مرة واحدة. كل حساب يدخل التطبيق باسم المستخدم، واللوحة بالبريد، بكلمة السر نفسها.

| الحساب | في التطبيق | في اللوحة | ما يفعله |
|---|---|---|---|
| المارشنت | `samar.merchant` | `merchant@samar.app` | يرد على رسائل الدعم الفني، ويرى المستخدمين والبلاغات فقط |
| الأدمن | `samar.admin` | `admin@samar.app` | كل شيء: المستخدمون والكوينز والشارات وأي غرفة عامة والمتجر والإعدادات |

داخل التطبيق: حسابي ← فريق سمر، ثم كلمة السر مرة ثانية. لإضافة موظفين آخرين للوحة استخدم قسم فريق الإدارة.

**مستخدم نسي كلمة السر:** افتح صفحته في اللوحة واختر "كلمة سر مؤقتة"، أو يستخدم هو رمز الاسترداد من شاشة الدخول.

## 3. التطبيق

مجلدا `android` و`ios` يصنعهما Flutter على جهازك، مرة واحدة:

```bash
cd mobile-app
flutter create --org com.samar --project-name samar --platforms android,ios .
cp env.example.json env.json
flutter pub get
dart run tool/setup_platforms.dart       # صلاحيات الميكروفون والصور والروابط، والعمل في الخلفية
flutter analyze && flutter test
flutter run --dart-define-from-file=env.json
```

التطبيق يستخدم خط الهاتف نفسه، فلا توجد خطوط داخله.

قيمة `API_URL` في `env.json`: القيمة الجاهزة `http://127.0.0.1:4000` تعمل على محاكي iOS، وعلى أي جهاز Android بعد `adb reverse tcp:4000 tcp:4000` (يشغله `3-run-app.bat` وحده). للتجربة بدون كابل اكتب عنوان جهازك على الشبكة.

## 4. الخدمات الخارجية

كل خدمة اختيارية. ما دامت بياناتها فارغة يتوقف ما يخصها فقط، ويرد الخادم برسالة واضحة.

| الخدمة | ما يتوقف بدونها | الإعداد في `backend/.env` |
|---|---|---|
| Cloudinary | رفع الصور والفيديو والصوت والملفات | `CLOUDINARY_*` |
| LiveKit | الصوت المباشر في الغرف | `LIVEKIT_*`، وعنوان الـ webhook ‏`/webhooks/livekit` |
| Firebase | الإشعارات والتطبيق مغلق | `FIREBASE_SERVICE_ACCOUNT`، وقيم `FIREBASE_*` في `mobile-app/env.json`، ومفتاح APNs لـ iOS |
| Google Play | شراء الكوينز على Android | `GOOGLE_PLAY_*` |
| App Store | شراء الكوينز على iOS | `APPLE_*`، وعنوان إشعارات الخادم V2 ‏`/webhooks/apple` |
| بوابة دفع على الويب | الشراء من المتصفح | `WEB_PAYMENT_SECRET` و`WEB_CHECKOUT_URL` |
| LibreTranslate | زر الترجمة | `TRANSLATE_*` |

**منتجات المتجرين:** أنشئ في Google Play وApp Store منتجات استهلاكية، ثم اكتب معرّف كل منتج في باقة الكوينز من لوحة الإدارة.

**بوابة الويب:** بعد الدفع ترسل البوابة `POST /webhooks/web` بهذا الشكل، ومعه الترويسة `x-signature` وهي HMAC-SHA256 (hex) للنص كما أُرسل بمفتاح `WEB_PAYMENT_SECRET`:

```json
{ "orderId": "…", "status": "paid", "amountMinor": 5000, "currency": "EGP" }
```

قيم `status`: ‏`paid` أو `failed` أو `refunded`. المبلغ والعملة يجب أن يطابقا الطلب، وإلا رُفض.

بيع الكوينز داخل تطبيق منشور على المتجرين يخضع لقواعد كل متجر. راجعها قبل تفعيل الدفع على الويب.

## 5. النشر

على VPS أوبنتو، من جهاز Windows: دبل كليك على `5-deploy.bat`. يرفع الكود إلى `/opt/samar`، ثم يشغل `deploy/setup.sh` هناك: Docker، وشهادة HTTPS، والخادم، واللوحة، وRedis. قاعدة البيانات تبقى على Atlas، فأضف عنوان السيرفر في Network Access. للتحديث شغّل الملف نفسه مرة أخرى؛ إعدادات السيرفر وبياناته لا تتغير.

إذا كان على السيرفر nginx شغال، يبقى في مكانه ويضاف سمر إليه كموقعين في `/etc/nginx/conf.d/samar.conf`، وشهادته من certbot. وإلا يشغل السكربت Caddy.

أوامر السيرفر: `sudo samar ps`، و`sudo samar logs -f backend`، و`sudo samar restart backend`. الإعدادات في `/opt/samar/backend/.env`، وبعد تعديلها أعد تشغيل backend.

عن طريق GitHub (مستودع خاص): على السيرفر `git clone` إلى `/opt/samar`، ثم `bash deploy/setup.sh`. بعدها كل تحديث: `git push` من جهازك، و`sudo samar update` على السيرفر. ملفات `.env` و`env.json` و`apk` لا تُرفع إلى Git.

للنشر بطريقة أخرى:

1. MongoDB Atlas، وRedis بخاصية الحفظ على القرص.
2. `backend/Dockerfile` و`admin-dashboard/Dockerfile` جاهزان. `docker compose --profile full up --build` يشغل الكل على جهازك.
3. أمام الخادم Nginx أو ما يشبهه مع HTTPS:

```nginx
upstream samar_api { ip_hash; server 127.0.0.1:4000; }
server {
  server_name api.example.com;
  client_max_body_size 1m;
  location / {
    proxy_pass http://samar_api;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_read_timeout 75s;
  }
}
```

4. اجعل `TRUST_PROXY=1` (عدد الوسطاء أمام Node)، وإلا سيرى الخادم كل الناس بعنوان واحد ويوقف التسجيل بسرعة.
5. `NODE_ENV=production`، وأسرار جديدة تختلف عن أسرار التطوير، و`CORS_ORIGINS` بعنوان اللوحة.
6. فحص الصحة: `/health/live` و`/health/ready`.
7. النسخ الاحتياطي: فعّله في Atlas، وجرّب الاستعادة مرة قبل الإطلاق.

بيئات التطوير والاختبار والإنتاج: ملف `.env` مستقل لكل واحدة، بقاعدة بيانات وRedis وأسرار منفصلة. لا ترفع أي `.env` إلى Git.

/**
 * The first text of the public policy pages, in Arabic and English, written for what this app really does.
 * The team changes any of them from the dashboard; an empty text there means this one.
 * Written as plain lines: "## " starts a heading, "- " a point, an empty line a new paragraph.
 * {app}, {owner}, {email}, {site} and {date} are filled in when the page is shown.
 */
export const LEGAL = {
  privacy: {
    ar: `آخر تحديث: {date}

يشرح هذا الإعلان كيف يجمع تطبيق {app} وموقعه البيانات ويستخدمها ويحميها. المسؤول عن التطبيق هو {owner}، ويمكنك التواصل معنا على {email}.

## البيانات التي نجمعها
- **بيانات الحساب:** اسم المستخدم، والاسم الظاهر، وكلمة المرور مشفّرة بطريقة لا يمكن عكسها، ورمز الاسترداد مشفّرًا.
- **الملف الشخصي (اختياري):** الصورة، والغلاف، والنبذة، والمدينة، والدولة، والنوع.
- **المحتوى الذي تنشره أو ترسله:** الرسائل الخاصة، ورسائل الغرف والمجموعات، والصور، والفيديو، والرسائل الصوتية، والملفات، والمنشورات، والتعليقات، والقصص.
- **العلاقات داخل التطبيق:** الأصدقاء، والمتابعون، والحظر، والانضمام للغرف والمجموعات والعائلات.
- **المشتريات والعملات:** الكوينز والهدايا والاشتراكات، وسجل العمليات. لا نرى بيانات بطاقتك: الدفع يتم عن طريق Google Play.
- **بيانات الجهاز والأمان:** نوع الجهاز، وإصدار التطبيق، ورمز الإشعارات، وعنوان IP، وأوقات الدخول، لحماية الحسابات ومنع الإساءة.
- **الموقع:** لا نجمع موقعك. يُرسل الموقع فقط إذا اخترت بنفسك مشاركته في محادثة.
- **البلاغات والدعم:** ما ترسله لفريق الدعم، والبلاغات التي ترسلها أو تُرسل عنك.

## المكالمات والصوت المباشر
المكالمات الصوتية ومكالمات الفيديو والصوت في الغرف تمر عبر خادم الصوت الخاص بنا، ولا يتم تسجيلها أو حفظها. نحفظ فقط من اتصل بمن، ومتى، وكم استمرت المكالمة.

## الرسائل الخاصة
- الرسائل الخاصة بين شخصين (النص والصور والفيديو والصوت) **مشفّرة من طرف إلى طرف**: تُشفَّر على موبايل المرسل ولا تُفتح إلا على موبايل المرسل والمستقبل. نحن لا نستطيع قراءتها.
- الخادم يحمل الرسالة المشفّرة حتى تصل، ويحتفظ بالرسائل الخاصة مدة أقصاها 30 يومًا ثم يحذفها، وتبقى نسختك على موبايلك.
- نرى فقط ما يلزم لتوصيل الرسالة: من أرسل لمن، ومتى، وحجمها.
- النسخة الاحتياطية اختيارية، وتُشفَّر على موبايلك بكلمة سر تختارها أنت ولا نعرفها. إذا نسيتها لا يمكن لأحد استرجاع الرسائل.
- عند الإبلاغ عن رسالة خاصة، يرسل موبايلك مفتاح تلك الرسالة وحدها مع البلاغ، فيستطيع فريق المراجعة قراءتها هي فقط والتأكد أنها بالضبط ما أُرسل.
- رسائل الغرف والمجموعات عامة بطبيعتها، وليست مشفّرة من طرف إلى طرف.
- الترجمة اختيارية وتعمل على خادمنا نفسه دون أي شركة أخرى. إذا طلبت ترجمة رسالة خاصة، يرسل موبايلك نصها إلى خادمنا ليُترجم ثم يُحذف (يبقى ناتج الترجمة في ذاكرة مؤقتة بضع ساعات فقط).

## كيف نستخدم البيانات
- تشغيل التطبيق: الحساب، والمحادثات، والغرف، والإشعارات، والمشتريات.
- الأمان: منع الحسابات المزيفة والاحتيال والإساءة، ومراجعة البلاغات.
- تحسين التطبيق وحل المشكلات.
لا نبيع بياناتك، ولا نستخدمها في إعلانات موجّهة.

## مع من نشارك البيانات
نستعين بمقدمي خدمات يعالجون البيانات نيابة عنا فقط لتشغيل التطبيق:
- **MongoDB Atlas:** قاعدة البيانات.
- **Cloudinary:** حفظ الصور والفيديو والملفات وعرضها.
- **Google Firebase:** إرسال الإشعارات.
- **Google Play:** الدفع والاشتراكات.
- **YouTube:** عند تشغيل أغنية في غرفة، تُعرض في مشغل YouTube الرسمي، ويطبّق YouTube سياسة الخصوصية الخاصة به.
- **مزود الاستضافة:** الخادم الذي يعمل عليه التطبيق.
وقد نكشف بيانات إذا طلبها القانون أو جهة رسمية مختصة، أو لحماية سلامة أي شخص.

## ما يراه الآخرون
اسمك الظاهر وصورتك وما تنشره في الغرف العامة يراه الآخرون. تتحكم من إعدادات الخصوصية في من يرى ملفك، ومن يراسلك، ومن يتصل بك، ومن يرى ظهورك أونلاين.

## مدة الاحتفاظ
نحتفظ ببيانات الحساب طالما الحساب موجود. الرسائل الخاصة تُحذف من الخادم بعد 30 يومًا على الأكثر. الرسائل التي تنتهي صلاحيتها تُحذف تلقائيًا. سجلات الأمان تُحفظ لفترة محدودة.

## حذف الحساب
يمكنك حذف حسابك في أي وقت من داخل التطبيق: أنا ← الأمان ← حذف الحساب، أو من صفحة {site}/delete-account. عند الحذف تُمسح بيانات ملفك الشخصي وعلاقاتك وأجهزتك فورًا، وتظهر رسائلك التي أرسلتها من قبل باسم "حساب محذوف". قد نحتفظ بسجل العمليات المالية للمدة التي يفرضها القانون.

## الأمان
نستخدم اتصالًا مشفّرًا (HTTPS)، والرسائل الخاصة مشفّرة من طرف إلى طرف، وكلمات المرور محفوظة مشفّرة، والصلاحيات داخل الفريق محدودة ومسجّلة.

## الأطفال
التطبيق مخصص لمن عمرهم 18 سنة فأكثر. لا نجمع عن قصد بيانات من هم أصغر من ذلك، وإذا علمنا بحساب لطفل نحذفه.

## حقوقك
يمكنك الاطلاع على بياناتك وتعديلها من داخل التطبيق، وطلب نسخة منها أو حذفها بمراسلتنا على {email}.

## التغييرات
قد نحدّث هذا الإعلان، وسنوضح التاريخ في أعلاه، ونخبرك داخل التطبيق إذا كان التغيير مهمًا.

## التواصل
{owner} — {email}`,
    en: `Last updated: {date}

This notice explains how the {app} app and its website collect, use and protect data. The app is run by {owner}. You can reach us at {email}.

## What we collect
- **Account:** your username, display name, your password stored as a one-way hash, and your recovery code stored the same way.
- **Profile (optional):** picture, cover, bio, city, country and gender.
- **What you send or post:** private messages, room and group messages, photos, videos, voice notes, files, posts, comments and stories.
- **Connections in the app:** friends, followers, blocks, and the rooms, groups and families you join.
- **Purchases and coins:** coins, gifts, subscriptions and their history. We never see your card: payments go through Google Play.
- **Device and security:** device model, app version, notification token, IP address and sign-in times, to protect accounts and stop abuse.
- **Location:** we do not collect it. It is sent only when you choose to share it in a chat.
- **Reports and support:** what you send to support, and reports made by you or about you.

## Calls and live voice
Voice calls, video calls and live voice in rooms pass through our own voice server and are never recorded or stored. We keep only who called whom, when, and for how long.

## Private messages
- Private messages between two people (text, photos, videos and voice) are **end-to-end encrypted**: they are encrypted on the sender's phone and open only on the sender's and the receiver's phones. We cannot read them.
- The server carries an encrypted message until it arrives, keeps private messages for 30 days at most, then deletes them; your copy stays on your phone.
- We see only what is needed to deliver it: who sent to whom, when, and its size.
- The backup is optional and is encrypted on your phone with a password you choose and we never learn. If you forget it, nobody can bring the messages back.
- When you report a private message, your phone sends the key of that one message with the report, so the review team can read that message only and check it is exactly what was sent.
- Room and group messages are public by nature and are not end-to-end encrypted.
- Translation is optional and runs on our own server, with no other company. When you translate a private message, your phone sends its text to our server to be translated, then it is dropped (the result stays in a temporary cache for a few hours only).

## How we use data
- To run the app: your account, chats, rooms, notifications and purchases.
- To keep it safe: stopping fake accounts, fraud and abuse, and reviewing reports.
- To improve the app and fix problems.
We do not sell your data or use it for targeted advertising.

## Who we share it with
Service providers process data on our behalf, only to run the app:
- **MongoDB Atlas:** the database.
- **Cloudinary:** storing and showing photos, videos and files.
- **Google Firebase:** sending notifications.
- **Google Play:** payments and subscriptions.
- **YouTube:** a song played in a room is shown in YouTube's official player, under YouTube's own privacy policy.
- **Our hosting provider:** the server the app runs on.
We may disclose data when the law or a competent authority requires it, or to protect someone's safety.

## What others see
Your display name, picture and what you post in public rooms are seen by others. In the privacy settings you choose who sees your profile, who may message or call you, and who sees you online.

## How long we keep it
Account data is kept while the account exists. Private messages leave the server after 30 days at most. Messages set to expire are deleted by themselves. Security logs are kept for a limited time.

## Deleting your account
You can delete your account at any time in the app: Me → Security → Delete account, or from {site}/delete-account. Your profile, connections and devices are erased at once; messages you sent earlier stay under "deleted account". Records of payments may be kept as long as the law requires.

## Security
Connections are encrypted (HTTPS), private messages are end-to-end encrypted, passwords are stored hashed, and team access is limited and logged.

## Children
The app is for people aged 18 and over. We do not knowingly collect data from younger people, and we delete an account when we learn it belongs to a child.

## Your rights
You can see and change your data in the app, and ask for a copy or for deletion by writing to {email}.

## Changes
We may update this notice. The date at the top will change, and the app will tell you about important changes.

## Contact
{owner} — {email}`,
  },
  terms: {
    ar: `آخر تحديث: {date}

باستخدامك تطبيق {app} فأنت توافق على هذه الشروط.

## الحساب
- يجب أن يكون عمرك 18 سنة فأكثر.
- أنت مسؤول عن حماية كلمة المرور ورمز الاسترداد، وعن كل ما يتم من حسابك.
- اسم المستخدم لا يتغير، والاسم الظاهر يتغير بحدود يحددها التطبيق.

## السلوك المسموح
يُمنع:
- الإساءة أو التهديد أو التحرش أو خطاب الكراهية.
- أي محتوى جنسي، وأي محتوى يستغل الأطفال أو يعرضهم للخطر بأي شكل.
- انتحال شخصية أحد، أو شخصية فريق التطبيق.
- الاحتيال، أو بيع الحسابات أو العملات خارج التطبيق.
- نشر محتوى لا تملك حقوقه، أو برامج ضارة، أو رسائل مزعجة.
يحق لنا حذف المحتوى المخالف، وإيقاف الحساب مؤقتًا أو نهائيًا.

## الكوينز والمشتريات
- الكوينز والهدايا والعناصر عملة افتراضية للاستخدام داخل التطبيق فقط، وليس لها قيمة نقدية.
- لا تُسترد قيمة المشتريات إلا كما تنص سياسة Google Play أو القانون.
- قد تتغير الأسعار والعناصر المتاحة.

## الغرف والمجموعات
صاحب الغرفة والمشرفون مسؤولون عن إدارتها، ويلتزمون بهذه الشروط. يحق لفريق التطبيق التدخل في أي غرفة.

## المحتوى
تبقى ملكية ما تنشره لك، وتمنحنا إذنًا بعرضه وتخزينه داخل التطبيق بالقدر اللازم لتشغيله.

## إيقاف الخدمة
قد نغيّر التطبيق أو نوقف بعض المزايا. ويمكنك ترك التطبيق وحذف حسابك في أي وقت.

## المسؤولية
نقدم التطبيق كما هو، ونبذل جهدنا ليعمل بأمان ودون انقطاع، لكن لا نضمن ذلك دائمًا. ولسنا مسؤولين عن محتوى المستخدمين.

## التواصل
{owner} — {email}`,
    en: `Last updated: {date}

By using {app} you agree to these terms.

## Your account
- You must be 18 or older.
- You keep your password and recovery code safe, and you are responsible for what happens on your account.
- The username never changes; the display name changes within limits set by the app.

## How to behave
It is not allowed to:
- Abuse, threaten, harass or spread hate.
- Post any sexual content, or anything that exploits or endangers children in any way.
- Pretend to be someone else, or a member of the app's team.
- Commit fraud, or sell accounts or coins outside the app.
- Post what you have no rights to, malware or spam.
We may remove content that breaks these rules and suspend or close accounts.

## Coins and purchases
- Coins, gifts and items are virtual goods for use in the app only and have no cash value.
- Purchases are refunded only as Google Play's policy or the law provides.
- Prices and items may change.

## Rooms and groups
Owners and moderators run their rooms and must follow these terms. The app's team may act in any room.

## Content
What you post stays yours. You allow us to store and show it in the app as far as needed to run it.

## Changes to the service
We may change the app or stop some features. You may leave and delete your account at any time.

## Liability
The app is provided as it is. We work to keep it safe and running, but cannot promise it always will be, and we are not responsible for what users post.

## Contact
{owner} — {email}`,
  },
  safety: {
    ar: `آخر تحديث: {date}

## معايير سلامة الأطفال
يلتزم {app} بعدم التسامح مطلقًا مع أي استغلال جنسي للأطفال أو إساءة إليهم (CSAE)، ومع أي مادة تتضمن ذلك (CSAM).

## ما نفعله
- التطبيق مخصص لمن عمرهم 18 سنة فأكثر، ونحذف أي حساب يتبين أنه لطفل.
- يُمنع أي محتوى جنسي، وأي تواصل يهدف لاستدراج الأطفال أو استغلالهم.
- يمكن لأي مستخدم الإبلاغ عن أي رسالة أو شخص أو غرفة من داخل التطبيق، وتراجع البلاغات بأولوية.
- عند ثبوت مخالفة نحذف المحتوى ونغلق الحساب نهائيًا، ونحفظ ما يلزم من أدلة.
- نبلّغ الجهات المختصة والسلطات الإقليمية والوطنية عن أي مادة استغلال جنسي للأطفال نعلم بها، ونتعاون معها وفقًا للقانون.

## الإبلاغ
- من داخل التطبيق: اضغط مطولًا على الرسالة أو افتح ملف الشخص، ثم اختر "إبلاغ".
- بالبريد: {email}

## جهة الاتصال المسؤولة
{owner} — {email}`,
    en: `Last updated: {date}

## Child safety standards
{app} has zero tolerance for child sexual abuse and exploitation (CSAE) and for any child sexual abuse material (CSAM).

## What we do
- The app is for people aged 18 and over, and we delete any account found to belong to a child.
- Sexual content is not allowed, nor any contact meant to groom or exploit children.
- Anyone can report a message, a person or a room from inside the app, and such reports are reviewed first.
- When a violation is confirmed we remove the content, close the account for good, and keep the evidence needed.
- We report child sexual abuse material we learn of to the relevant regional and national authorities, and work with them as the law requires.

## How to report
- In the app: press and hold the message, or open the person's profile, then choose "Report".
- By email: {email}

## Contact for child safety
{owner} — {email}`,
  },
  deletion: {
    ar: `## حذف حسابك في {app}

### من داخل التطبيق (الأسرع)
1. افتح التطبيق وادخل على **أنا**.
2. اختر **الأمان**.
3. اضغط **حذف الحساب** وأكّد.

### بدون التطبيق
أرسل رسالة إلى **{email}** من فضلك، واكتب فيها اسم المستخدم الخاص بك (@username) وأنك تريد حذف الحساب. سنطلب منك ما يثبت أن الحساب لك، ثم نحذفه خلال 30 يومًا على الأكثر.

## ما الذي يُحذف
- الملف الشخصي كله: الاسم، والصورة، والغلاف، والنبذة، والمدينة، والدولة، والنوع.
- كلمة المرور ورمز الاسترداد، وكل الأجهزة والجلسات.
- الأصدقاء، والمتابعات، والحظر، وزيارات الملف.
- اسم المستخدم والاسم الظاهر يتحرران فورًا.

## ما يبقى
- الرسائل التي أرسلتها لغيرك تبقى عندهم، لكن باسم "حساب محذوف" ودون صورتك.
- سجل العمليات المالية يُحفظ للمدة التي يفرضها القانون.

الحذف نهائي ولا يمكن التراجع عنه.`,
    en: `## Deleting your {app} account

### In the app (fastest)
1. Open the app and go to **Me**.
2. Choose **Security**.
3. Tap **Delete account** and confirm.

### Without the app
Write to **{email}** with your username (@username) and that you want the account deleted. We will ask you to show the account is yours, then delete it within 30 days at most.

## What is deleted
- Your whole profile: name, picture, cover, bio, city, country and gender.
- Your password and recovery code, and all devices and sessions.
- Friends, follows, blocks and profile visits.
- Your username and display name are freed at once.

## What stays
- Messages you sent to others stay with them, under "deleted account" and without your picture.
- Records of payments are kept as long as the law requires.

Deletion is final and cannot be undone.`,
  },
};

export const PAGES = { privacy: 'privacy', terms: 'terms', 'child-safety': 'safety', 'delete-account': 'deletion' };

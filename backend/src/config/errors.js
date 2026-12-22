/** code: [http status, English, Arabic] — the single source of every API error. */
export const ERRORS = {
  VALIDATION_ERROR: [400, 'Some fields are invalid.', 'في بيانات غير صحيحة.'],
  UNAUTHENTICATED: [401, 'Please sign in again.', 'سجّل الدخول من جديد.'],
  SESSION_REVOKED: [401, 'This session was ended.', 'تم إنهاء هذه الجلسة.'],
  INVALID_CREDENTIALS: [401, 'The sign-in details are not correct.', 'بيانات الدخول غير صحيحة.'],
  WRONG_LOGIN: [401, 'Wrong username or password.', 'اسم المستخدم أو كلمة السر غير صحيحة.'],
  WRONG_PASSWORD: [422, 'The current password is not correct.', 'كلمة السر الحالية غير صحيحة.'],
  PASSWORD_WEAK: [422, 'Choose a password that is harder to guess.', 'اختر كلمة سر أصعب في التخمين.'],
  PASSWORD_REQUIRED: [422, 'Set a password first, so you can come back.', 'ضع كلمة سر أولًا حتى تستطيع العودة لحسابك.'],
  ACCOUNT_BANNED: [403, 'This account is banned.', 'هذا الحساب محظور.'],
  ACCOUNT_SUSPENDED: [403, 'This account is suspended for now.', 'هذا الحساب موقوف مؤقتًا.'],
  MESSAGING_RESTRICTED: [403, 'You cannot send messages right now.', 'لا يمكنك إرسال رسائل حاليًا.'],
  FORBIDDEN: [403, 'You do not have permission to do this.', 'ليس لديك صلاحية لهذا الإجراء.'],
  FEATURE_BLOCKED: [403, 'The team has switched this off for your account.', 'أوقفت الإدارة هذه الميزة لحسابك.'],
  OWNER_PROTECTED: [403, 'Nobody can change, remove or ban the creator.', 'لا يمكن لأحد تغيير دور المنشئ أو طرده أو حظره.'],
  GUARD_WARNING: [422, 'This message breaks the rules of this place. Repeating it leads to a penalty.', 'هذه الرسالة مخالفة لقواعد المكان. تكرارها يعرّضك للعقوبة.'],
  GUARD_ACTION: [403, 'You were stopped here for breaking the rules.', 'تم إيقافك هنا بسبب تكرار المخالفة.'],
  NETWORK_BANNED: [403, 'Sign-in from this network is stopped for now.', 'الدخول من هذه الشبكة متوقف حاليًا.'],
  STAFF_LOCKED: [403, 'Enter your password to open the team tools.', 'اكتب كلمة السر لفتح أدوات الفريق.'],
  PRIVACY_RESTRICTED: [403, 'This person limits who can do this.', 'هذا المستخدم قيّد من يمكنه فعل ذلك.'],
  NOT_FOUND: [404, 'Not found.', 'غير موجود.'],
  USER_NOT_FOUND: [404, 'User not found.', 'المستخدم غير موجود.'],
  CONFLICT: [409, 'This was already done.', 'تم تنفيذ ذلك من قبل.'],
  DEVICE_EXISTS: [409, 'This device already has an account.', 'هذا الجهاز مسجّل بالفعل.'],
  USERNAME_TAKEN: [409, 'This username is taken.', 'اسم المستخدم محجوز.'],
  NAME_TAKEN: [409, 'This name is already used.', 'هذا الاسم مستخدم بالفعل.'],
  NAME_TOO_SHORT: [422, 'The name is too short.', 'الاسم قصير جدًا.'],
  NAME_TOO_LONG: [422, 'The name is too long.', 'الاسم طويل جدًا.'],
  NAME_INVALID: [422, 'Use at least one letter in the name.', 'اكتب حرفًا واحدًا على الأقل في الاسم.'],
  NAME_NOT_ALLOWED: [422, 'This name is not allowed.', 'هذا الاسم غير مسموح به.'],
  NAME_RESERVED: [422, 'This name is reserved for the official team.', 'هذا الاسم محجوز للفريق الرسمي.'],
  REGISTRATION_CLOSED: [403, 'Registration is closed right now.', 'التسجيل مغلق حاليًا.'],
  CANNOT_TARGET_SELF: [422, 'You cannot do this to yourself.', 'لا يمكنك تنفيذ هذا على نفسك.'],
  FRIEND_LIMIT: [422, 'The friends limit was reached.', 'تم الوصول للحد الأقصى للأصدقاء.'],
  EDIT_WINDOW_PASSED: [422, 'It is too late to edit this message.', 'انتهى وقت تعديل الرسالة.'],
  DELETE_WINDOW_PASSED: [422, 'It is too late to delete this for everyone.', 'انتهى وقت الحذف لدى الجميع.'],
  PIN_LIMIT: [422, 'Too many pinned messages.', 'وصلت للحد الأقصى للرسائل المثبتة.'],
  MEDIA_INVALID: [422, 'This file cannot be used here.', 'لا يمكن استخدام هذا الملف هنا.'],
  FILE_TOO_LARGE: [413, 'The file is too large.', 'حجم الملف كبير جدًا.'],
  USERNAME_LOCKED: [409, 'The username cannot be changed.', 'اسم المستخدم لا يمكن تغييره.'],
  RENAME_LIMIT: [429, 'You changed your name too many times this month.', 'غيّرت اسمك العدد المسموح بيه الشهر ده.'],
  VIDEO_TOO_LONG: [422, 'The video is too long.', 'الفيديو أطول من المسموح.'],
  RATE_LIMITED: [429, 'Too many attempts. Wait a little and try again.', 'محاولات كثيرة. انتظر قليلًا ثم حاول مجددًا.'],
  INSUFFICIENT_COINS: [402, 'You do not have enough coins.', 'رصيدك من الكوينز لا يكفي.'],
  WALLET_FROZEN: [403, 'Your wallet is frozen. Contact support.', 'محفظتك مجمّدة. تواصل مع الدعم.'],
  NOT_AVAILABLE: [422, 'This is not available right now.', 'هذا غير متاح حاليًا.'],
  LIMIT_REACHED: [422, 'You reached the limit.', 'وصلت للحد المسموح.'],
  ALREADY_OWNED: [409, 'You already own this.', 'أنت تملك هذا بالفعل.'],
  NOT_OWNED: [403, 'You do not own this.', 'أنت لا تملك هذا.'],
  GIF_REQUIRED: [403, 'An animated picture needs the animated picture pass from the store.', 'الصورة المتحركة تحتاج تصريح الصورة المتحركة من المتجر.'],
  ENTRY_REQUIRED: [403, 'A custom entry message comes with VIP, or from the store.', 'رسالة الدخول الخاصة تأتي مع VIP أو من المتجر.'],
  CONFIRM_REQUIRED: [422, 'Please confirm this change first.', 'أكّد هذا التغيير أولًا.'],
  NAME_ENGLISH_ONLY: [422, 'Use English letters only (A-Z).', 'استخدم حروفًا إنجليزية فقط (A-Z).'],
  PAYMENT_INVALID: [422, 'The store did not confirm this payment.', 'لم يؤكد المتجر عملية الدفع.'],
  PAYMENT_NOT_CONFIGURED: [503, 'This payment method is not set up yet.', 'طريقة الدفع غير مفعّلة بعد.'],
  SPACE_FULL: [422, 'It is full.', 'اكتمل العدد.'],
  NOT_MEMBER: [403, 'Join first.', 'انضم أولًا.'],
  SPACE_BANNED: [403, 'You are banned here.', 'أنت محظور هنا.'],
  SPACE_MUTED: [403, 'You are muted here.', 'أنت مكتوم هنا.'],
  READ_ONLY: [403, 'Only moderators can write now.', 'الكتابة للمشرفين فقط الآن.'],
  SPACE_LOCKED: [403, 'It is locked now.', 'مغلقة حاليًا.'],
  SLOW_MODE: [429, 'Slow mode is on. Wait a little.', 'الوضع البطيء مفعّل. انتظر قليلًا.'],
  CONTENT_RESTRICTED: [403, 'This kind of message is not allowed here.', 'هذا النوع من الرسائل غير مسموح هنا.'],
  CALL_NOT_ALLOWED: [403, 'This person accepts calls only from some people.', 'هذا الشخص لا يستقبل مكالمات منك.'],
  CALL_BUSY: [409, 'This person is in another call.', 'هذا الشخص في مكالمة أخرى.'],
  CALL_OVER: [409, 'This call has ended.', 'انتهت هذه المكالمة.'],
  CALLS_NOT_CONFIGURED: [503, 'Calls are not set up on this server yet.', 'المكالمات غير مفعّلة على الخادم بعد.'],
  AUDIO_NOT_CONFIGURED: [503, 'Live audio is not set up on this server yet.', 'الصوت المباشر غير مفعّل على الخادم بعد.'],
  AUDIO_NOT_LIVE: [409, 'There is no live session.', 'لا توجد جلسة صوتية الآن.'],
  SEAT_TAKEN: [409, 'This seat is not free.', 'هذا المقعد غير متاح.'],
  PUBLISHING_REQUIRED: [403, 'You need a publishing pass to post.', 'تحتاج إلى صلاحية نشر لكتابة منشور.'],
  POLL_CLOSED: [422, 'This poll is closed.', 'انتهى هذا الاستطلاع.'],
  TICKET_CLOSED: [422, 'This ticket is closed. Reopen it first.', 'التذكرة مغلقة. أعد فتحها أولًا.'],
  TRANSLATE_NOT_CONFIGURED: [503, 'Translation is not set up yet.', 'الترجمة غير مفعّلة بعد.'],
  LINK_UNAVAILABLE: [422, 'No preview for this link.', 'لا توجد معاينة لهذا الرابط.'],
  GAMES_OFF: [403, 'Games are switched off here.', 'الألعاب متوقفة هنا.'],
  GAME_FULL: [409, 'The table is full.', 'اكتمل عدد اللاعبين.'],
  GAME_OVER: [409, 'This game has ended.', 'انتهت هذه اللعبة.'],
  GAME_NEEDS_PLAYERS: [422, 'More players are needed to start.', 'تحتاج إلى لاعبين أكثر للبدء.'],
  GAME_MOVE: [422, 'This move is not possible now.', 'هذه الحركة غير ممكنة الآن.'],
  NOT_YOUR_TURN: [422, 'It is not your turn.', 'ليس دورك الآن.'],
  SAID_THE_WORD: [422, 'You cannot say the word itself.', 'لا يمكنك كتابة الكلمة نفسها.'],
  NO_CONTENT: [422, 'The team has not added enough content for this game yet.', 'لم تُضف الإدارة محتوى كافيًا لهذه اللعبة بعد.'],
  ROOM_BUSY: [409, 'One of the two rooms is in a challenge now.', 'إحدى الغرفتين في تحدٍّ الآن.'],
  INVITE_CODE: [422, 'This invitation code does not work.', 'رمز الدعوة غير صحيح.'],
  ALREADY_IN_FAMILY: [409, 'You are already in a family.', 'أنت في عائلة بالفعل.'],
  MAINTENANCE: [503, 'The app is under maintenance.', 'التطبيق تحت الصيانة.'],
  MEDIA_NOT_CONFIGURED: [503, 'Uploads are not set up on this server yet.', 'رفع الملفات غير مفعّل على الخادم بعد.'],
  INTERNAL_ERROR: [500, 'Something went wrong. Try again.', 'حدث خطأ. حاول مرة أخرى.'],
};

export class AppError extends Error {
  constructor(code, details) {
    super(code);
    const entry = ERRORS[code];
    if (!entry) throw new Error(`Unknown error code ${code}`);
    this.code = code;
    this.status = entry[0];
    this.details = details;
  }

  toBody(lang = 'ar') {
    const [, en, ar] = ERRORS[this.code];
    return { error: { code: this.code, message: lang === 'en' ? en : ar, ...(this.details && { details: this.details }) } };
  }
}

export const langOf = (header) => (/^\s*en/i.test(header ?? '') ? 'en' : 'ar');

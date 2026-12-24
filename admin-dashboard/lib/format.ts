const tz = 'Africa/Cairo';
export const num = (n: number) => new Intl.NumberFormat('ar-EG').format(n);
export const dateTime = (iso: string) => new Intl.DateTimeFormat('ar-EG', { dateStyle: 'medium', timeStyle: 'short', timeZone: tz }).format(new Date(iso));
export const dayLabel = (day: string) => new Intl.DateTimeFormat('ar-EG', { day: 'numeric', month: 'long', timeZone: 'UTC' }).format(new Date(day));

export const STATUS: Record<string, string> = { active: 'نشط', suspended: 'موقوف', banned: 'محظور', deleted: 'محذوف' };
export const ROLES: Record<string, string> = { superadmin: 'المالك', admin: 'مدير', moderator: 'مشرف', support: 'دعم فني', finance: 'مالية' };
export const REASONS: Record<string, string> = {
  spam: 'رسائل مزعجة', harassment: 'مضايقة', hate: 'كراهية', sexual: 'محتوى جنسي', violence: 'عنف', impersonation: 'انتحال شخصية', scam: 'احتيال', other: 'سبب آخر',
};
export const FEATURES: Record<string, [string, string]> = {
  chat: ['الرسائل الخاصة', 'فتح محادثات وإرسال وتعديل'], rooms: ['الغرف', 'الانضمام والكتابة والتفاعل'], groups: ['المجموعات', 'الانضمام والكتابة والتفاعل'], create: ['إنشاء الغرف والمجموعات', ''], audio: ['الصوت المباشر', 'الاستماع والتحدث'],
  stories: ['القصص', 'النشر والرد'], tweets: ['المنشورات', 'النشر والتعليق'], gifts: ['إرسال الهدايا', ''], store: ['الشراء', 'المتجر وVIP وتعزيز الغرف'], profile: ['تعديل الملف الشخصي', 'الاسم والصورة والنبذة'], media: ['رفع الصور والملفات', ''], social: ['إضافة أصدقاء ومتابعة', ''], games: ['الألعاب والتحديات', 'فتح الألعاب والانضمام إليها'],
};
export const SPACE_ROLES: Record<string, string> = { owner: 'المنشئ', super_admin: 'أونر', admin: 'أدمن', moderator: 'مشرف', member: 'عضو' };
export const ACTIONS: Record<string, string> = {
  'game.stop': 'إيقاف لعبة', 'referral.accept': 'قبول دعوة', 'referral.reject': 'رفض دعوة', 'family.update': 'تعديل عائلة', 'family.remove': 'حل عائلة', 'payout.paid': 'تحويل أرباح', 'payout.reject': 'رفض تحويل أرباح',
  'user.limits': 'إيقاف مميزات', 'user.device': 'إخراج جهاز', 'user.erase': 'حذف محتوى مستخدم', 'user.room_remove': 'إخراج من الغرف', 'user.room_ban': 'حظر من الغرف', 'user.room_unban': 'فك حظر من الغرف', 'item.give': 'منح منتج', 'item.take': 'سحب منتج', 'wallet.charge': 'شحن كوينز', 'user.rank': 'تغيير رتبة', 'network.open': 'فتح شبكة',
  'admin.login': 'دخول مسؤول', 'admin.create': 'إضافة مسؤول', 'admin.update': 'تعديل مسؤول', 'user.ban': 'حظر مستخدم', 'user.suspend': 'إيقاف مستخدم',
  'user.reactivate': 'إعادة تفعيل مستخدم', 'user.restrict': 'منع من المراسلة', 'user.unrestrict': 'السماح بالمراسلة', 'user.verify': 'توثيق حساب', 'user.password': 'كلمة سر مؤقتة',
  'user.unverify': 'إلغاء توثيق', 'user.profile': 'تعديل ملف مستخدم', 'user.revoke_sessions': 'إنهاء جلسات مستخدم', 'report.actioned': 'إجراء على بلاغ',
  'user.badge': 'شارة مستخدم', 'badge.assign': 'منح شارة', 'badge.revoke': 'سحب شارة', 'wallet.adjust': 'تعديل رصيد', 'wallet.freeze': 'تجميد محفظة', 'wallet.unfreeze': 'فك تجميد محفظة', 'payment.refund': 'استرداد دفعة',
  'subscription.grant': 'منح اشتراك', 'subscription.end': 'إنهاء اشتراك', 'publishing.set': 'صلاحية نشر', 'publishing.suspend': 'إيقاف النشر', 'content.remove': 'حذف محتوى', 'tweet.feature': 'تمييز منشور',
  'room.update': 'تعديل غرفة', 'room.remove': 'حذف غرفة', 'group.update': 'تعديل مجموعة', 'group.remove': 'حذف مجموعة', 'support.update': 'تعديل تذكرة', catalog: 'تعديلات الكتالوج',
  'report.dismissed': 'رفض بلاغ', 'settings.update': 'تعديل الإعدادات',
};
export const LEDGER: Record<string, string> = { coin_purchase: 'شراء كوينز', charge: 'شحن من الإدارة', store_purchase: 'شراء من المتجر', gift_send: 'إرسال هدية', gift_reward: 'نصيب من هدية', boost: 'تعزيز غرفة', subscription: 'اشتراك', promo: 'منحة', adjustment: 'خصم إداري', refund: 'استرداد', reward: 'مكافأة مهمة أو مستوى', referral: 'دعوة صديق', family: 'عائلة', earning: 'أرباح غرفة', rename: 'تغيير الاسم الظاهر' };
export const GAMES: Record<string, string> = { quiz: 'المسابقة', ludo: 'لودو', snakes: 'السلم والثعبان', domino: 'دومينو', word: 'كلمة السر', connect4: 'أربعة في صف', race: 'سباق الحساب', talent: 'مسرح المواهب', pool: 'البلياردو', hop: 'الحجلة' };
export const PRIORITY: Record<string, string> = { low: 'منخفضة', normal: 'عادية', high: 'عالية', urgent: 'عاجلة' };
export const money = (minor: number, currency: string) => new Intl.NumberFormat('ar-EG', { style: 'currency', currency: currency || 'EGP' }).format(minor / 100);

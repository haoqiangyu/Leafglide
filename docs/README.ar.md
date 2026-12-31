# Leafglide

اقرأ ملفات Markdown المحلية على Mac وعاينها في فايندر بضغطة على مفتاح المسافة.

[الموقع الرسمي](https://leafglide.app/ar/) · [تنزيل التطبيق وملاحظات الإصدار](https://github.com/haoqiangyu/Leafglide/releases/latest) · [دليل الاستخدام](../Resources/ar.lproj/Guide.md) · [اللغات الأخرى](../README.md#languages)

## التثبيت

يعمل Leafglide على macOS 14 والإصدارات الأحدث. تتضمن حزمة DMG نفسها القارئ وملحق المعاينة السريعة لأجهزة Mac بمعالجات Apple وIntel.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · افتح ملف DMG واسحب Leafglide إلى مجلد «التطبيقات» وشغّله من هناك مرة واحدة.

اختر **التطبيق الافتراضي والمعاينة السريعة…** من قائمة Leafglide. يمكنك تفعيل الملحق في إعدادات النظام مع إبقاء تطبيقك الافتراضي الحالي. حدّد ملفًا في فايندر واضغط على مفتاح المسافة.

## القراءة والتنقل

| الإجراء | الاختصار |
| --- | --- |
| فتح الملفات | `⌘O` |
| تصفّح مجلد | `⇧⌘O` |
| البحث في أسماء الملفات ومحتواها داخل المجلد | `⇧⌘F` |

![ملاحظات عن رصد النجوم في Leafglide مع عناوين وجدول وشفرة Swift](reading.png)

[ملاحظات رصد النجوم بالصينية](山间观星笔记.md)

**النص والمصدر** يبدّل ⁦⌘/⁩ بين العرض المنسّق ومصدر Markdown. يمكنك قراءة الحواشي والمعادلات ومخططات Mermaid ونسخ الجداول كاملة أو خلية واحدة.

**التحرير** يفتح القارئ الملفات للقراءة فقط. اضغط ⁦⇧⌘E⁩ لاختيار محرر خارجي. عند الحفظ يتحدّث المستند ويحاول القارئ الاحتفاظ بموضعك.

لتغيير اللغة، اضغط ⁦⌘,⁩ واختر **عام ← اللغة ← العربية**. يتبع ملحق فايندر لغة النظام.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** يحمّل التطبيق ملفات UTF-8 الكبيرة على أجزاء حسب الحاجة. قد تتجاوز المستندات شديدة التعقيد حدود المعالجة. تعرض المعاينة السريعة المعادلات ومخططات Mermaid عند الإمكان وتحمّل الملفات الكبيرة عند الطلب، لذا يكون موضع التمرير تقريبيًا وقد يختلف تنسيق الجداول والشفرة عند حدود الأجزاء.

## Homebrew · التحديث

- **التحديث** · `brew update` → `brew upgrade --cask leafglide`
- **إدارة نسخة مطابقة مثبّتة من ملف DMG باستخدام Homebrew** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## البناء من المصدر

يلزم تثبيت Xcode الكامل وNode.js وnpm وPython 3. يتطلب البناء الأول اتصالًا بالإنترنت لتنزيل تبعيات [Swift](../Package.resolved) و[npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## المساهمة والترخيص

عند [الإبلاغ عن مشكلة](https://github.com/haoqiangyu/Leafglide/issues) اذكر إصدار macOS ونوع المعالج وخطوات إعادة المشكلة. أرفق مثال Markdown صغيرًا بعد حذف المسارات والبيانات الخاصة.

يخضع المشروع [للإصدار الثالث فقط من رخصة GNU GPL](../LICENSE). راجع [معلومات المصدر والترخيص](../COPYING.md). تحتفظ [المكوّنات والخطوط](../Resources/ThirdParty.json) برخصها الخاصة.

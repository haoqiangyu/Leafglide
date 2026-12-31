# Leafglide

اپنے Mac پر مقامی Markdown فائلیں پڑھیں اور Finder میں اسپیس دبا کر فوری جائزہ لیں۔

[ویب سائٹ](https://leafglide.app/ur/) · [ڈاؤن لوڈ اور ریلیز کی تفصیل](https://github.com/haoqiangyu/Leafglide/releases/latest) · [صارف رہنما](../Resources/ur.lproj/Guide.md) · [دیگر زبانیں](../README.md#languages)

## تنصیب

‏Leafglide کے لیے macOS 14 یا اس کے بعد کا ورژن درکار ہے۔ ایک ہی DMG میں Apple silicon اور Intel دونوں طرح کے Mac کے لیے ایپ اور Finder کی Quick Look ایکسٹینشن شامل ہیں۔

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · ڈاؤن لوڈ کی گئی DMG کھولیں۔ Leafglide کو Applications فولڈر میں گھسیٹیں اور ایک بار وہاں سے چلائیں۔

‏Leafglide کے مینیو میں **ڈیفالٹ ایپ اور فوری جائزہ…** چنیں۔ آپ موجودہ ڈیفالٹ ایپ برقرار رکھتے ہوئے سسٹم کی ترتیبات میں ایکسٹینشن فعال کر سکتے ہیں۔ Finder میں فائل چن کر اسپیس دبائیں۔

## پڑھنا اور تلاش کرنا

| عمل | شارٹ کٹ |
| --- | --- |
| فائلیں کھولیں | `⌘O` |
| فولڈر کھولیں | `⇧⌘O` |
| فولڈر میں فائلوں کے نام اور متن تلاش کریں | `⇧⌘F` |

![Leafglide میں ستاروں کے مشاہدے کے نوٹس، سرخیاں، جدول اور Swift کوڈ](reading.png)

[ستاروں کے مشاہدے کے چینی نوٹس](山间观星笔记.md)

**متن اور ماخذ** خوب صورت ترتیب اور Markdown ماخذ کے درمیان تبدیلی کے لیے ⁦⌘/⁩ دبائیں۔ حاشیے، رنگین کوڈ، فارمولے اور Mermaid خاکے پڑھیں۔ چوڑا جدول افقی طور پر سرکائیں اور کوئی خانہ یا پورا جدول نقل کریں۔

**ترمیم** دستاویزات صرف پڑھنے کے لیے کھلتی ہیں۔ ⁦⇧⌘E⁩ سے بیرونی ایڈیٹر چنیں۔ فائل محفوظ کرنے پر ایپ متن تازہ کر کے آپ کی جگہ برقرار رکھنے کی کوشش کرتی ہے۔

زبان بدلنے کے لیے ⁦⌘,⁩ دبا کر **عمومی ← زبان ← اردو** چنیں۔ Finder کا جائزہ سسٹم کی زبان استعمال کرتا ہے۔

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** ایپ بڑی UTF-8 فائلیں ضرورت کے مطابق حصوں میں لوڈ کرتی ہے۔ بہت پیچیدہ دستاویزات مقررہ حدود سے بڑھ سکتی ہیں۔ فوری جائزے میں جہاں ممکن ہو، فارمولے اور Mermaid خاکے رینڈر کیے جاتے ہیں۔ بڑی فائلیں ضرورت کے مطابق حصوں میں لوڈ ہوتی ہیں، اس لیے اسکرول کی جگہ تخمینی ہو سکتی ہے اور حصوں کی سرحد پر جدول یا کوڈ کی ترتیب بدل سکتی ہے۔

## Homebrew · اپ ڈیٹ

- **اپ ڈیٹ** · `brew update` → `brew upgrade --cask leafglide`
- **DMG سے نصب کردہ بالکل وہی ایپ Homebrew کے ذریعے منظم کریں** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## سورس کوڈ سے ایپ بنائیں

مکمل Xcode، Node.js، npm اور Python 3 درکار ہیں۔ پہلی بار [Swift](../Package.resolved) اور [npm](../package-lock.json) کے پیکیج حاصل کرنے کے لیے انٹرنیٹ درکار ہو گا۔

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## رائے اور لائسنس

[مسئلہ درج کرتے وقت](https://github.com/haoqiangyu/Leafglide/issues) macOS کا ورژن، پروسیسر کی قسم اور مسئلہ دہرانے کے مراحل لکھیں۔ ممکن ہو تو ذاتی راستے اور نجی معلومات ہٹا کر ایک مختصر Markdown مثال شامل کریں۔

منصوبے پر [GNU GPL کا صرف تیسرا ورژن](../LICENSE) لاگو ہے۔ [سورس اور لائسنس کی تفصیل](../COPYING.md) بھی دیکھیں۔ [دیگر اجزا اور فونٹس](../Resources/ThirdParty.json) کے اپنے لائسنس برقرار رہتے ہیں۔

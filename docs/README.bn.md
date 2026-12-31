# Leafglide

Mac-এ স্থানীয় Markdown ফাইল পড়ুন। Finder-এ প্রিভিউ দেখতে Space চাপুন।

[ওয়েবসাইট](https://leafglide.app/bn/) · [macOS-এর জন্য ডাউনলোড ও চেকসাম](https://github.com/haoqiangyu/Leafglide/releases/latest) · [ব্যবহার নির্দেশিকা](../Resources/bn.lproj/Guide.md) · [অন্যান্য ভাষা](../README.md#languages)

## ইনস্টল করুন

Leafglide macOS 14 ও পরবর্তী সংস্করণে Markdown পড়ার অ্যাপ। নথি সরাসরি আপনার Mac থেকে খোলে। অ্যাকাউন্ট খোলা বা ফাইল আমদানি করার প্রয়োজন নেই।

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Apple silicon ও Intel Mac-এর জন্য একই ইউনিভার্সাল DMG ব্যবহার করুন। DMG খুলে Leafglide-কে Applications-এ টেনে দিন। সেখান থেকে একবার চালু করুন।

**Leafglide → ডিফল্ট অ্যাপ ও কুইক লুক…** থেকে ডাবল-ক্লিকে কোন অ্যাপ খুলবে বাছুন। Finder-এ Space চেপে প্রিভিউ পেতে সিস্টেম সেটিংসে Leafglide-এর কুইক লুক এক্সটেনশন চালু করুন। দুটি সেটিংস আলাদা।

## পড়া ও খোঁজা

| কাজ | শর্টকাট |
| --- | --- |
| ফাইল খুলুন | `⌘O` |
| ফোল্ডার খুলুন | `⇧⌘O` |
| ফোল্ডার জুড়ে ফাইলের নাম ও বিষয়বস্তু খুঁজুন | `⇧⌘F` |

![Leafglide-এ তারা দেখার নোট, সূচি, সারণি ও Swift কোড](reading.png)

[চীনা ভাষায় লেখা নোট](山间观星笔记.md)

কোডে রঙ, পাদটীকা, সূত্র ও Mermaid চিত্র দেখুন। চওড়া সারণি আড়াআড়ি স্ক্রল করুন। একটি ঘর বা পুরো সারণি কপি করুন।

Leafglide-এ নথি শুধু পড়া যায়। `⇧⌘E` দিয়ে বাইরের এডিটরে খুলুন। সেভ করার পর Leafglide নথি আবার পড়ে আগের অবস্থানে ফেরার চেষ্টা করে। শেষ উইন্ডো বন্ধ করলে অ্যাপও বন্ধ হয়ে যায়।

**⌘, → সাধারণ → ভাষা** থেকে বাংলা বাছুন। যেকোনো সময় **সহায়তা → ব্যবহার নির্দেশিকা** থেকে নির্দেশিকা খুলতে পারবেন।

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** অ্যাপটি বড় UTF-8 ফাইল প্রয়োজন অনুযায়ী অংশে অংশে লোড করে। অনেক বেশি লাইন বা অতিরিক্ত জটিল গঠনের জন্যও সীমা আছে। কুইক লুক প্রয়োজন অনুযায়ী বড় ফাইল লোড করে। স্ক্রলের অবস্থান আনুমানিক। দুই অংশের সীমানায় সারণি ও কোডের বিন্যাস আলাদা হতে পারে। সম্ভব হলে সূত্র ও Mermaid চিত্র রেন্ডার করা হয়।

## Homebrew · আপডেট করুন

- **আপডেট করুন** · `brew update` → `brew upgrade --cask leafglide`
- **DMG থেকে ইনস্টল করা হুবহু একই কপি Homebrew দিয়ে পরিচালনা করুন** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## উৎস থেকে বিল্ড

সম্পূর্ণ Xcode, Node.js, npm ও Python 3 লাগবে। প্রথমবার [Swift](../Package.resolved) ও [npm](../package-lock.json)-এর নির্ভরতা ডাউনলোডের জন্য ইন্টারনেট সংযোগ দরকার।

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## মতামত ও লাইসেন্স

[সমস্যা জানানোর সময়](https://github.com/haoqiangyu/Leafglide/issues) macOS সংস্করণ, চিপের ধরন, সমস্যা ঘটানোর ধাপ এবং প্রকাশযোগ্য ছোট উদাহরণ দিন। ব্যক্তিগত পাথ, তথ্য ও পাসওয়ার্ড সরিয়ে নিন।

Leafglide [GNU GPL v3.0 only](../LICENSE) লাইসেন্সে বিতরণ করা হয়। [উৎস ও লাইসেন্সের বিবরণ](../COPYING.md) এবং [তৃতীয় পক্ষের উপাদান ও ফন্টের তালিকা](../Resources/ThirdParty.json) দেখুন।

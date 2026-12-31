# Leafglide

Mac पर स्थानीय Markdown फ़ाइलें पढ़ें। Finder में पूर्वावलोकन के लिए Space दबाएँ।

[वेबसाइट](https://leafglide.app/hi/) · [macOS के लिए डाउनलोड और चेकसम](https://github.com/haoqiangyu/Leafglide/releases/latest) · [उपयोगकर्ता गाइड](../Resources/hi.lproj/Guide.md) · [अन्य भाषाएँ](../README.md#languages)

## इंस्टॉल करें

Leafglide macOS 14 और बाद के संस्करणों के लिए केवल पढ़ने वाला ऐप है। फ़ाइलें सीधे Mac पर खुलती हैं। किसी खाते या फ़ाइलों को आयात करने की ज़रूरत नहीं है।

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Apple silicon और Intel, दोनों के लिए एक ही यूनिवर्सल DMG है। इसे खोलें, Leafglide को Applications में खींचें और वहाँ से एक बार चलाएँ।

**Leafglide → डिफ़ॉल्ट ऐप और क्विक लुक…** में डबल-क्लिक के लिए ऐप चुनें। Finder में Space से पूर्वावलोकन के लिए सिस्टम सेटिंग्स में Leafglide का क्विक लुक एक्सटेंशन चालू करें। दोनों सेटिंग्स अलग हैं।

## पढ़ें और खोजें

| काम | शॉर्टकट |
| --- | --- |
| फ़ाइलें खोलें | `⌘O` |
| फ़ोल्डर खोलें | `⇧⌘O` |
| पूरे फ़ोल्डर में फ़ाइलों के नाम और सामग्री खोजें | `⇧⌘F` |

![Leafglide में तारों के अवलोकन के नोट्स, रूपरेखा, तालिका और Swift कोड](reading.png)

[चीनी भाषा के नोट्स](山间观星笔记.md)

कोड हाइलाइटिंग, फ़ुटनोट, सूत्र और Mermaid आरेख देखें। चौड़ी तालिका को आड़ा स्क्रॉल करें और सेल या पूरी तालिका कॉपी करें।

`⇧⌘E` से बाहरी संपादक खोलें। सहेजने के बाद Leafglide दस्तावेज़ फिर पढ़ता है और पढ़ने की जगह बनाए रखने की कोशिश करता है। अंतिम विंडो बंद करते ही ऐप भी बंद हो जाता है।

**⌘, → सामान्य → भाषा** में हिन्दी चुनें। गाइड को कभी भी **सहायता → उपयोगकर्ता गाइड** से खोलें।

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** ऐप बड़ी UTF-8 फ़ाइलों को ज़रूरत के अनुसार हिस्सों में लोड करता है। बहुत अधिक पंक्तियों या जटिल संरचना वाली फ़ाइलों पर अन्य सीमाएँ लागू हो सकती हैं। क्विक लुक बड़ी फ़ाइलों को ज़रूरत के अनुसार पढ़ता है। स्क्रॉल का स्थान अनुमानित है और खंडों के बीच तालिका व कोड का रूप बदल सकता है। जहाँ संभव हो, सूत्र और Mermaid आरेख रेंडर होते हैं।

## Homebrew · अपडेट करें

- **अपडेट करें** · `brew update` → `brew upgrade --cask leafglide`
- **DMG से इंस्टॉल की गई हूबहू इसी कॉपी को Homebrew से प्रबंधित करें** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## स्रोत से बनाएँ

पूरा Xcode, Node.js, npm और Python 3 चाहिए। पहली बार [Swift](../Package.resolved) और [npm](../package-lock.json) की निर्भरताएँ डाउनलोड करने के लिए इंटरनेट चाहिए।

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## प्रतिक्रिया और लाइसेंस

[समस्या दर्ज करते समय](https://github.com/haoqiangyu/Leafglide/issues) macOS संस्करण, चिप, समस्या दोहराने के चरण और छोटा सार्वजनिक उदाहरण दें। निजी पथ, व्यक्तिगत जानकारी और पासवर्ड हटा दें।

Leafglide [GNU GPL v3.0 only](../LICENSE) के तहत उपलब्ध है। [स्रोत और लाइसेंस विवरण](../COPYING.md) और [तृतीय-पक्ष घटकों व फ़ॉन्ट की सूची](../Resources/ThirdParty.json) देखें।

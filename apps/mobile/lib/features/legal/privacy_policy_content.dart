/// The Privacy Policy text in every language the app offers, kept apart from the screen so it can be reviewed and translated on its own.
///
/// Every statement here was checked against what the app and its database actually hold (users, customers, audit_logs, refresh_tokens,
/// device_tokens, file_assets; GPS only on request; OpenStreetMap tiles; Google Fonts). When the app changes what it collects, change this file.
/// Square brackets mark facts only the business can supply (legal name, contact details, retention periods): they are placeholders, not invented data.
library;

enum PolicyLanguage { english, tamil, hindi }

class PolicySection {
  final String heading;
  final String? intro;
  final List<String> bullets;
  final String? outro;
  const PolicySection(this.heading, {this.intro, this.bullets = const [], this.outro});
}

class PolicyDocument {
  final String title, back, languageLabel, lastUpdated;
  final List<PolicySection> sections;
  const PolicyDocument({required this.title, required this.back, required this.languageLabel, required this.lastUpdated, required this.sections});
}

/// Names exactly as the dropdown shows them, in the required order: English, தமிழ், हिन्दी.
const policyLanguageNames = {
  PolicyLanguage.english: 'English',
  PolicyLanguage.tamil: 'தமிழ்',
  PolicyLanguage.hindi: 'हिन्दी',
};

PolicyDocument policyFor(PolicyLanguage l) => switch (l) {
  PolicyLanguage.english => _english,
  PolicyLanguage.tamil => _tamil,
  PolicyLanguage.hindi => _hindi,
};

const _english = PolicyDocument(
  title: 'PRIVACY POLICY',
  back: 'Back to Sign in',
  languageLabel: 'Language',
  lastUpdated: 'Last updated: 14 December 2026',
  sections: [
    PolicySection('1. About INAIVO',
      intro: "INAIVO is a business application that helps a distribution agency manage its products, prices, stock, orders, invoices, deliveries and customers. Accounts are created by your agency's administrator. This policy explains what information the app handles and why."),
    PolicySection('2. Information We Collect',
      intro: 'Depending on your role, INAIVO may collect and store:',
      bullets: [
        'Account details: your name, phone number, email address, role and account status. Your password is stored only as a one-way scrambled value (a hash); it cannot be read back.',
        'Sign-in and session details: the time of your last sign-in, failed sign-in attempts, and a record of the sessions on your devices (including a device label where the app provides one).',
        'Shop and customer details: shop name, owner name, phone, address, city, state, postal code, GST number (if provided), customer code, route, credit limit and discount.',
        'Business records: products, prices, stock, orders and bill requests, invoices, payments and deliveries, and the approvals and requests linked to them.',
        "Password reset requests: the phone number or email you enter, and the administrator's decision.",
        'Photos and images that you choose to upload, such as a profile photo, product images or an agency logo.',
        'Activity records (audit log): who changed which record and when, with a request reference and the network (IP) address the request came from.',
        'Notification details: if push notifications are enabled on your device, a device notification token and the notifications sent to you.',
      ]),
    PolicySection('3. How We Use Your Information',
      intro: 'We use information to:',
      bullets: [
        'Sign you in and keep your account secure.',
        "Run the agency's business: catalogue, prices, stock, orders, invoices, payments, deliveries and routes.",
        'Show each person only what their role allows.',
        'Keep a record of changes for accountability and to investigate problems.',
        'Send notifications and answer password reset or support requests.',
      ],
      outro: 'The app does not contain advertising.'),
    PolicySection('4. Location, Camera and Photos',
      bullets: [
        "Location: INAIVO asks for your device location only when you choose to use your current location to set a shop's position. Your device asks for your permission first. The saved latitude and longitude are stored with the customer record and can be changed by users who are allowed to edit it. INAIVO does not track your location continuously.",
        'Camera and gallery: used only when you choose to take or select a photo.',
      ]),
    PolicySection('5. Who Can See Your Information',
      bullets: [
        'People in your agency can see information according to their role (administrator, office staff, salesman or customer). Access is limited by role.',
        'If you share an invoice (for example as a PDF or a shared link), the person who receives it can see what is on that invoice.',
        'We share information with service providers only as far as needed to run INAIVO (see section 6), or when the law requires it.',
      ]),
    PolicySection('6. Third-Party Services',
      intro: 'INAIVO relies on these services, which may process information while the app runs:',
      bullets: [
        'Cloud hosting and database: the INAIVO server runs on Render, the database and file storage on Supabase, and the web app on Vercel.',
        'Maps: when a map is shown, map images are requested from OpenStreetMap, which can see your IP address and the area you view.',
        'Fonts: the app may load text fonts from Google Fonts, which can see your IP address.',
        'Push notifications: if enabled, Google Firebase Cloud Messaging delivers notifications to your device.',
      ],
      outro: 'These providers have their own privacy policies.'),
    PolicySection('7. Storage, Security and Retention',
      bullets: [
        'In the released app, information is sent over encrypted (HTTPS) connections.',
        'Passwords are stored as hashes, access is limited by role, and the database also enforces access rules.',
        'Your sign-in session is kept on your device so that you stay signed in. Signing out removes it and ends the session.',
        'No online system is completely secure, and we cannot guarantee absolute security.',
        "We keep information for as long as it is needed to run the agency's business and to meet accounting, tax and legal record-keeping needs. [Retention periods: to be confirmed by the business.]",
      ]),
    PolicySection('8. Your Choices and Rights',
      bullets: [
        "Ask your agency's administrator to correct your name, phone number, email or other details.",
        'You can allow or deny location, camera and notification permissions in your device settings; some features will not work without them.',
        'You can sign out at any time.',
        'To ask about the information held about you, or to request its deletion where the law and business records allow, contact us using the details below.',
      ]),
    PolicySection('9. Changes to This Policy',
      intro: 'We may update this policy if the app or legal requirements change. The latest version will be available on this page, with the date it was last updated.'),
    PolicySection('10. Contact Us',
      intro: 'For questions or requests about privacy:',
      bullets: [
        'Organisation: [Legal business name]',
        'Email: [Official contact email]',
        'Address: [Official business address]',
      ]),
  ],
);

const _tamil = PolicyDocument(
  title: 'தனியுரிமைக் கொள்கை',
  back: 'உள்நுழைவுக்குத் திரும்பு',
  languageLabel: 'மொழி',
  lastUpdated: 'கடைசியாகப் புதுப்பிக்கப்பட்டது: 14 டிசம்பர் 2026',
  sections: [
    PolicySection('1. INAIVO பற்றி',
      intro: 'INAIVO என்பது ஒரு விநியோக நிறுவனம் தனது பொருட்கள், விலைகள், இருப்பு, ஆர்டர்கள், விலைப்பட்டியல்கள் (இன்வாய்ஸ்), விநியோகங்கள் மற்றும் வாடிக்கையாளர்களை நிர்வகிக்க உதவும் வணிகப் பயன்பாடு. கணக்குகளை உங்கள் நிறுவனத்தின் நிர்வாகி உருவாக்குகிறார். இந்தப் பயன்பாடு எந்தத் தகவலைக் கையாள்கிறது, ஏன் என்பதை இந்தக் கொள்கை விளக்குகிறது.'),
    PolicySection('2. நாங்கள் சேகரிக்கும் தகவல்கள்',
      intro: 'உங்கள் பணிப்பொறுப்பைப் பொறுத்து, INAIVO பின்வருவனவற்றைச் சேகரித்துச் சேமிக்கலாம்:',
      bullets: [
        'கணக்கு விவரங்கள்: உங்கள் பெயர், தொலைபேசி எண், மின்னஞ்சல், பணிப்பொறுப்பு மற்றும் கணக்கு நிலை. உங்கள் கடவுச்சொல் மீண்டும் படிக்க முடியாத ஒருவழி மறைக்குறியீடாக (hash) மட்டுமே சேமிக்கப்படும்.',
        'உள்நுழைவு மற்றும் அமர்வு விவரங்கள்: கடைசியாக உள்நுழைந்த நேரம், தோல்வியடைந்த உள்நுழைவு முயற்சிகள், உங்கள் சாதனங்களில் உள்ள அமர்வுகளின் பதிவு (பயன்பாடு வழங்கினால் சாதனப் பெயர் உட்பட).',
        'கடை மற்றும் வாடிக்கையாளர் விவரங்கள்: கடைப் பெயர், உரிமையாளர் பெயர், தொலைபேசி, முகவரி, நகரம், மாநிலம், அஞ்சல் குறியீடு, GST எண் (வழங்கப்பட்டால்), வாடிக்கையாளர் குறியீடு, வழித்தடம், கடன் வரம்பு மற்றும் தள்ளுபடி.',
        'வணிகப் பதிவுகள்: பொருட்கள், விலைகள், இருப்பு, ஆர்டர்கள் மற்றும் பில் கோரிக்கைகள், விலைப்பட்டியல்கள், கட்டணங்கள், விநியோகங்கள் மற்றும் அவற்றுடன் தொடர்புடைய ஒப்புதல்கள், கோரிக்கைகள்.',
        'கடவுச்சொல் மீட்டமைப்புக் கோரிக்கைகள்: நீங்கள் உள்ளிடும் தொலைபேசி எண் அல்லது மின்னஞ்சல், மற்றும் நிர்வாகியின் முடிவு.',
        'நீங்கள் தேர்ந்தெடுத்துப் பதிவேற்றும் புகைப்படங்கள் மற்றும் படங்கள் (சுயவிவரப் படம், பொருள் படங்கள், நிறுவன லோகோ போன்றவை).',
        'செயல்பாட்டுப் பதிவுகள் (தணிக்கைப் பதிவு): எந்தப் பதிவை யார், எப்போது மாற்றினார் என்பது, கோரிக்கைக் குறிப்பு எண் மற்றும் கோரிக்கை வந்த நெட்வொர்க் (IP) முகவரியுடன்.',
        'அறிவிப்பு விவரங்கள்: உங்கள் சாதனத்தில் புஷ் அறிவிப்புகள் இயக்கப்பட்டிருந்தால், சாதன அறிவிப்பு டோக்கன் மற்றும் உங்களுக்கு அனுப்பப்பட்ட அறிவிப்புகள்.',
      ]),
    PolicySection('3. உங்கள் தகவலை நாங்கள் எவ்வாறு பயன்படுத்துகிறோம்',
      intro: 'தகவலை நாங்கள் பின்வரும் நோக்கங்களுக்காகப் பயன்படுத்துகிறோம்:',
      bullets: [
        'உங்களை உள்நுழையச் செய்யவும், உங்கள் கணக்கைப் பாதுகாக்கவும்.',
        'நிறுவனத்தின் வணிகத்தை நடத்த: பொருள் பட்டியல், விலைகள், இருப்பு, ஆர்டர்கள், விலைப்பட்டியல்கள், கட்டணங்கள், விநியோகங்கள் மற்றும் வழித்தடங்கள்.',
        'ஒவ்வொருவருக்கும் அவரது பணிப்பொறுப்பு அனுமதிக்கும் தகவலை மட்டும் காட்ட.',
        'பொறுப்புடைமைக்காகவும் பிரச்சினைகளை ஆராய்வதற்காகவும் மாற்றங்களின் பதிவை வைத்திருக்க.',
        'அறிவிப்புகளை அனுப்பவும், கடவுச்சொல் மீட்டமைப்பு அல்லது உதவிக் கோரிக்கைகளுக்குப் பதிலளிக்கவும்.',
      ],
      outro: 'இந்தப் பயன்பாட்டில் விளம்பரங்கள் இல்லை.'),
    PolicySection('4. இருப்பிடம், கேமரா மற்றும் புகைப்படங்கள்',
      bullets: [
        'இருப்பிடம்: ஒரு கடையின் இடத்தை அமைக்க உங்கள் தற்போதைய இருப்பிடத்தைப் பயன்படுத்த நீங்கள் தேர்ந்தெடுக்கும்போது மட்டுமே INAIVO உங்கள் சாதன இருப்பிடத்தைக் கேட்கிறது. அதற்கு முன் உங்கள் சாதனம் அனுமதி கேட்கும். சேமிக்கப்படும் அட்சரேகை, தீர்க்கரேகை வாடிக்கையாளர் பதிவுடன் வைக்கப்படும்; அதைத் திருத்த அனுமதி உள்ளவர்கள் மாற்றலாம். INAIVO உங்கள் இருப்பிடத்தைத் தொடர்ந்து கண்காணிப்பதில்லை.',
        'கேமரா மற்றும் கேலரி: நீங்கள் புகைப்படம் எடுக்க அல்லது தேர்ந்தெடுக்க முடிவு செய்யும்போது மட்டுமே பயன்படுத்தப்படும்.',
      ]),
    PolicySection('5. உங்கள் தகவலை யார் பார்க்கலாம்',
      bullets: [
        'உங்கள் நிறுவனத்தில் உள்ளவர்கள் தங்கள் பணிப்பொறுப்புக்கு (நிர்வாகி, அலுவலகப் பணியாளர், விற்பனையாளர் அல்லது வாடிக்கையாளர்) ஏற்பத் தகவலைப் பார்க்கலாம். அணுகல் பணிப்பொறுப்பின்படி வரையறுக்கப்பட்டுள்ளது.',
        'நீங்கள் ஒரு விலைப்பட்டியலைப் பகிர்ந்தால் (எடுத்துக்காட்டாக PDF அல்லது பகிர்வு இணைப்பாக), அதைப் பெறுபவர் அந்த விலைப்பட்டியலில் உள்ளவற்றைப் பார்க்கலாம்.',
        'INAIVO-வை இயக்கத் தேவையான அளவு மட்டுமே சேவை வழங்குநர்களுடன் தகவலைப் பகிர்கிறோம் (பிரிவு 6 பார்க்கவும்); சட்டப்படி தேவைப்பட்டாலும் பகிரலாம்.',
      ]),
    PolicySection('6. மூன்றாம் தரப்புச் சேவைகள்',
      intro: 'INAIVO பின்வரும் சேவைகளைச் சார்ந்துள்ளது; பயன்பாடு இயங்கும்போது இவை தகவலைச் செயலாக்கக்கூடும்:',
      bullets: [
        'கிளவுட் ஹோஸ்டிங் மற்றும் தரவுத்தளம்: INAIVO சர்வர் Render-இலும், தரவுத்தளமும் கோப்புச் சேமிப்பும் Supabase-இலும், வலைப் பயன்பாடு Vercel-இலும் இயங்குகின்றன.',
        'வரைபடங்கள்: வரைபடம் காட்டப்படும்போது, வரைபடப் படங்கள் OpenStreetMap-இலிருந்து கோரப்படுகின்றன; அது உங்கள் IP முகவரியையும் நீங்கள் பார்க்கும் பகுதியையும் அறியக்கூடும்.',
        'எழுத்துருக்கள்: பயன்பாடு Google Fonts-இலிருந்து எழுத்துருக்களை ஏற்றக்கூடும்; அது உங்கள் IP முகவரியை அறியக்கூடும்.',
        'புஷ் அறிவிப்புகள்: இயக்கப்பட்டிருந்தால், உங்கள் சாதனத்திற்கு அறிவிப்புகளை வழங்க Google Firebase Cloud Messaging பயன்படுத்தப்படுகிறது.',
      ],
      outro: 'இந்தச் சேவை வழங்குநர்களுக்கு அவர்களுடைய சொந்த தனியுரிமைக் கொள்கைகள் உள்ளன.'),
    PolicySection('7. சேமிப்பு, பாதுகாப்பு மற்றும் வைத்திருக்கும் காலம்',
      bullets: [
        'வெளியிடப்பட்ட பயன்பாட்டில், தகவல் மறையாக்கப்பட்ட (HTTPS) இணைப்புகள் வழியாக அனுப்பப்படுகிறது.',
        'கடவுச்சொற்கள் hash வடிவில் சேமிக்கப்படுகின்றன; அணுகல் பணிப்பொறுப்பின்படி வரையறுக்கப்படுகிறது; தரவுத்தளமும் அணுகல் விதிகளைச் செயல்படுத்துகிறது.',
        'நீங்கள் தொடர்ந்து உள்நுழைந்திருக்க, உங்கள் உள்நுழைவு அமர்வு உங்கள் சாதனத்தில் வைக்கப்படுகிறது. வெளியேறினால் அது நீக்கப்பட்டு அமர்வு முடிவடையும்.',
        'எந்த ஆன்லைன் அமைப்பும் முழுமையாகப் பாதுகாப்பானது அல்ல; முழுமையான பாதுகாப்பை எங்களால் உறுதியளிக்க முடியாது.',
        'நிறுவனத்தின் வணிகத்தை நடத்தவும், கணக்கியல், வரி மற்றும் சட்டப் பதிவுப் பராமரிப்புத் தேவைகளைப் பூர்த்தி செய்யவும் தேவைப்படும் காலம் வரை தகவலை வைத்திருக்கிறோம். [வைத்திருக்கும் காலம்: வணிக உரிமையாளரால் உறுதிப்படுத்தப்பட வேண்டும்.]',
      ]),
    PolicySection('8. உங்கள் தேர்வுகளும் உரிமைகளும்',
      bullets: [
        'உங்கள் பெயர், தொலைபேசி எண், மின்னஞ்சல் அல்லது பிற விவரங்களைத் திருத்த உங்கள் நிறுவன நிர்வாகியிடம் கேளுங்கள்.',
        'இருப்பிடம், கேமரா, அறிவிப்பு அனுமதிகளை உங்கள் சாதன அமைப்புகளில் அனுமதிக்கலாம் அல்லது மறுக்கலாம்; அவை இல்லாமல் சில வசதிகள் செயல்படாது.',
        'நீங்கள் எப்போது வேண்டுமானாலும் வெளியேறலாம்.',
        'உங்களைப் பற்றி வைத்திருக்கும் தகவல் குறித்துக் கேட்க, அல்லது சட்டமும் வணிகப் பதிவுகளும் அனுமதிக்கும் இடங்களில் அதை நீக்கக் கோர, கீழே உள்ள விவரங்கள் மூலம் எங்களைத் தொடர்பு கொள்ளுங்கள்.',
      ]),
    PolicySection('9. இந்தக் கொள்கையில் மாற்றங்கள்',
      intro: 'பயன்பாடு அல்லது சட்டத் தேவைகள் மாறினால் இந்தக் கொள்கையைப் புதுப்பிக்கலாம். சமீபத்திய பதிப்பு, அது கடைசியாகப் புதுப்பிக்கப்பட்ட தேதியுடன் இந்தப் பக்கத்தில் கிடைக்கும்.'),
    PolicySection('10. எங்களைத் தொடர்பு கொள்ள',
      intro: 'தனியுரிமை தொடர்பான கேள்விகள் அல்லது கோரிக்கைகளுக்கு:',
      bullets: [
        'நிறுவனம்: [சட்டப்படியான வணிகப் பெயர்]',
        'மின்னஞ்சல்: [அதிகாரப்பூர்வ தொடர்பு மின்னஞ்சல்]',
        'முகவரி: [அதிகாரப்பூர்வ வணிக முகவரி]',
      ]),
  ],
);

const _hindi = PolicyDocument(
  title: 'गोपनीयता नीति',
  back: 'साइन इन पर वापस जाएँ',
  languageLabel: 'भाषा',
  lastUpdated: 'अंतिम अपडेट: 14 दिसंबर 2026',
  sections: [
    PolicySection('1. INAIVO के बारे में',
      intro: 'INAIVO एक व्यावसायिक एप्लिकेशन है जो किसी वितरण एजेंसी को अपने उत्पाद, कीमतें, स्टॉक, ऑर्डर, इनवॉइस, डिलीवरी और ग्राहक प्रबंधित करने में मदद करता है। खाते आपकी एजेंसी के एडमिनिस्ट्रेटर द्वारा बनाए जाते हैं। यह नीति बताती है कि ऐप कौन-सी जानकारी संभालता है और क्यों।'),
    PolicySection('2. हम कौन-सी जानकारी एकत्र करते हैं',
      intro: 'आपकी भूमिका के अनुसार, INAIVO निम्नलिखित जानकारी एकत्र और संग्रहीत कर सकता है:',
      bullets: [
        'खाते का विवरण: आपका नाम, फ़ोन नंबर, ईमेल, भूमिका और खाते की स्थिति। आपका पासवर्ड केवल एकतरफ़ा एन्क्रिप्टेड मान (हैश) के रूप में सहेजा जाता है; उसे वापस पढ़ा नहीं जा सकता।',
        'साइन-इन और सत्र का विवरण: अंतिम साइन-इन का समय, असफल साइन-इन प्रयास, और आपके उपकरणों पर सत्रों का रिकॉर्ड (जहाँ ऐप देता है वहाँ उपकरण का लेबल भी)।',
        'दुकान और ग्राहक का विवरण: दुकान का नाम, मालिक का नाम, फ़ोन, पता, शहर, राज्य, पिन कोड, GST नंबर (यदि दिया गया हो), ग्राहक कोड, रूट, क्रेडिट सीमा और छूट।',
        'व्यावसायिक रिकॉर्ड: उत्पाद, कीमतें, स्टॉक, ऑर्डर और बिल अनुरोध, इनवॉइस, भुगतान, डिलीवरी, तथा उनसे जुड़ी स्वीकृतियाँ और अनुरोध।',
        'पासवर्ड रीसेट अनुरोध: आपके द्वारा दर्ज फ़ोन नंबर या ईमेल, और एडमिनिस्ट्रेटर का निर्णय।',
        'वे फ़ोटो और चित्र जिन्हें आप स्वयं अपलोड करना चुनते हैं, जैसे प्रोफ़ाइल फ़ोटो, उत्पाद के चित्र या एजेंसी का लोगो।',
        'गतिविधि रिकॉर्ड (ऑडिट लॉग): किस रिकॉर्ड को किसने और कब बदला, अनुरोध संदर्भ और उस नेटवर्क (IP) पते के साथ जिससे अनुरोध आया।',
        'सूचना विवरण: यदि आपके उपकरण पर पुश नोटिफ़िकेशन चालू हैं, तो उपकरण का नोटिफ़िकेशन टोकन और आपको भेजी गई सूचनाएँ।',
      ]),
    PolicySection('3. हम आपकी जानकारी का उपयोग कैसे करते हैं',
      intro: 'हम जानकारी का उपयोग इन उद्देश्यों के लिए करते हैं:',
      bullets: [
        'आपको साइन इन कराने और आपके खाते को सुरक्षित रखने के लिए।',
        'एजेंसी का व्यवसाय चलाने के लिए: कैटलॉग, कीमतें, स्टॉक, ऑर्डर, इनवॉइस, भुगतान, डिलीवरी और रूट।',
        'हर व्यक्ति को केवल वही दिखाने के लिए जो उसकी भूमिका अनुमति देती है।',
        'जवाबदेही के लिए और समस्याओं की जाँच के लिए बदलावों का रिकॉर्ड रखने के लिए।',
        'सूचनाएँ भेजने और पासवर्ड रीसेट या सहायता अनुरोधों का उत्तर देने के लिए।',
      ],
      outro: 'ऐप में कोई विज्ञापन नहीं हैं।'),
    PolicySection('4. स्थान, कैमरा और फ़ोटो',
      bullets: [
        'स्थान: INAIVO आपके उपकरण का स्थान केवल तब माँगता है जब आप किसी दुकान की स्थिति तय करने के लिए अपना वर्तमान स्थान उपयोग करना चुनते हैं। इससे पहले आपका उपकरण अनुमति माँगता है। सहेजे गए अक्षांश और देशांतर ग्राहक रिकॉर्ड के साथ रखे जाते हैं, और जिन उपयोगकर्ताओं को संपादन की अनुमति है वे उन्हें बदल सकते हैं। INAIVO आपके स्थान को लगातार ट्रैक नहीं करता।',
        'कैमरा और गैलरी: केवल तब उपयोग होते हैं जब आप फ़ोटो लेना या चुनना तय करते हैं।',
      ]),
    PolicySection('5. आपकी जानकारी कौन देख सकता है',
      bullets: [
        'आपकी एजेंसी के लोग अपनी भूमिका (एडमिनिस्ट्रेटर, ऑफ़िस स्टाफ़, सेल्समैन या ग्राहक) के अनुसार जानकारी देख सकते हैं। पहुँच भूमिका के आधार पर सीमित है।',
        'यदि आप कोई इनवॉइस साझा करते हैं (उदाहरण के लिए PDF या साझा लिंक के रूप में), तो उसे पाने वाला व्यक्ति उस इनवॉइस में लिखी जानकारी देख सकता है।',
        'हम सेवा प्रदाताओं के साथ जानकारी केवल उतनी ही साझा करते हैं जितनी INAIVO चलाने के लिए ज़रूरी हो (खंड 6 देखें), या जब क़ानून द्वारा आवश्यक हो।',
      ]),
    PolicySection('6. तृतीय-पक्ष सेवाएँ',
      intro: 'INAIVO इन सेवाओं पर निर्भर है, जो ऐप चलने के दौरान जानकारी को प्रोसेस कर सकती हैं:',
      bullets: [
        'क्लाउड होस्टिंग और डेटाबेस: INAIVO सर्वर Render पर, डेटाबेस और फ़ाइल संग्रहण Supabase पर, और वेब ऐप Vercel पर चलता है।',
        'मानचित्र: जब मानचित्र दिखाया जाता है, तो मानचित्र के चित्र OpenStreetMap से माँगे जाते हैं, जो आपका IP पता और आपके द्वारा देखा गया क्षेत्र देख सकता है।',
        'फ़ॉन्ट: ऐप Google Fonts से टेक्स्ट फ़ॉन्ट लोड कर सकता है, जो आपका IP पता देख सकता है।',
        'पुश नोटिफ़िकेशन: यदि चालू हों, तो आपके उपकरण तक सूचनाएँ पहुँचाने के लिए Google Firebase Cloud Messaging का उपयोग होता है।',
      ],
      outro: 'इन सेवा प्रदाताओं की अपनी गोपनीयता नीतियाँ हैं।'),
    PolicySection('7. भंडारण, सुरक्षा और अवधि',
      bullets: [
        'जारी किए गए ऐप में जानकारी एन्क्रिप्टेड (HTTPS) कनेक्शन से भेजी जाती है।',
        'पासवर्ड हैश के रूप में सहेजे जाते हैं, पहुँच भूमिका के आधार पर सीमित है, और डेटाबेस भी पहुँच के नियम लागू करता है।',
        'आप साइन इन रहें, इसके लिए आपका साइन-इन सत्र आपके उपकरण पर रखा जाता है। साइन आउट करने पर वह हटा दिया जाता है और सत्र समाप्त हो जाता है।',
        'कोई भी ऑनलाइन प्रणाली पूरी तरह सुरक्षित नहीं होती, और हम पूर्ण सुरक्षा की गारंटी नहीं दे सकते।',
        'हम जानकारी को तब तक रखते हैं जब तक एजेंसी का व्यवसाय चलाने और लेखा, कर तथा क़ानूनी रिकॉर्ड की आवश्यकताएँ पूरी करने के लिए ज़रूरी हो। [रखने की अवधि: व्यवसाय द्वारा पुष्टि की जानी है।]',
      ]),
    PolicySection('8. आपके विकल्प और अधिकार',
      bullets: [
        'अपना नाम, फ़ोन नंबर, ईमेल या अन्य विवरण सुधारने के लिए अपनी एजेंसी के एडमिनिस्ट्रेटर से कहें।',
        'आप अपने उपकरण की सेटिंग में स्थान, कैमरा और नोटिफ़िकेशन की अनुमति दे या रोक सकते हैं; इनके बिना कुछ सुविधाएँ काम नहीं करेंगी।',
        'आप किसी भी समय साइन आउट कर सकते हैं।',
        'आपके बारे में रखी गई जानकारी के बारे में पूछने, या जहाँ क़ानून और व्यावसायिक रिकॉर्ड अनुमति दें वहाँ उसे हटाने का अनुरोध करने के लिए, नीचे दिए विवरण से हमसे संपर्क करें।',
      ]),
    PolicySection('9. इस नीति में बदलाव',
      intro: 'ऐप या क़ानूनी आवश्यकताएँ बदलने पर हम इस नीति को अपडेट कर सकते हैं। नवीनतम संस्करण इसी पेज पर उसकी अंतिम अपडेट तिथि के साथ उपलब्ध होगा।'),
    PolicySection('10. हमसे संपर्क करें',
      intro: 'गोपनीयता से जुड़े सवालों या अनुरोधों के लिए:',
      bullets: [
        'संस्था: [कानूनी व्यावसायिक नाम]',
        'ईमेल: [आधिकारिक संपर्क ईमेल]',
        'पता: [आधिकारिक व्यावसायिक पता]',
      ]),
  ],
);

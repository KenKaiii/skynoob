import Foundation

/// A lone word that halts the work.
enum Interruption: String {
    case wait, stop, cancel

    /// `language` is the one being listened for. The English words work in all of them.
    init?(_ text: String, in language: String = "en") {
        let said = text.lowercased(with: Locale(identifier: language)).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard let word = Self(rawValue: said) ?? Self.words[language]?[said] else { return nil }
        self = word
    }

    static let words: [String: [String: Interruption]] = spoken.mapValues { row in
        var all = [String: Interruption]()
        for (word, line) in [(Interruption.stop, row.stop), (.cancel, row.cancel), (.wait, row.wait)] {
            for said in line.components(separatedBy: ", ") { all[said] = word }
        }
        return all
    }

    private static let chinese = (stop: "停, 停下, 停下来, 停下來, 停止, 停低", cancel: "取消", wait: "等等, 等一下, 等一等, 等会儿, 等陣, 等阵")
    private static let spoken: [String: (stop: String, cancel: String, wait: String)] = [
        "ar": ("توقف, قف, ستوب", "إلغاء, الغاء, ألغ", "انتظر, استنى"),
        "bn": ("থামো, থামুন, থাম", "বাতিল, বাতিল করো, বাতিল করুন", "অপেক্ষা করো, অপেক্ষা করুন, দাঁড়াও"),
        "ca": ("atura, atura't, para, prou", "cancel·la, cancel·lar", "espera"),
        "cs": ("stůj, zastav, přestaň", "zruš, zrušit", "počkej, čekej, počkat"),
        "da": ("stands, stop det, hold op", "annuller, annullér, fortryd", "vent"),
        "de": ("stopp, halt, anhalten, hör auf", "abbrechen, abbruch", "warte, warten, warte mal"),
        "el": ("σταμάτα, σταμάτησε, στοπ", "ακύρωση, ακύρωσε, άκυρο", "περίμενε"),
        "es": ("para, detente, alto, basta", "cancela, cancelar", "espera, espérate"),
        "fi": ("seis, pysähdy, pysäytä, lopeta", "peruuta, peru", "odota"),
        "fr": ("arrête, arrêtez, arrête-toi", "annule, annulez, annuler", "attends, attendez"),
        "gu": ("રોકો, થોભો", "રદ કરો", "રાહ જુઓ"),
        "he": ("עצור, עצרי, תעצור, תעצרי, תפסיק", "בטל, ביטול", "חכה, חכי, רגע"),
        "hi": ("रुको, रुकिए, रुक जाओ, स्टॉप", "रद्द करो, रद्द करें, कैंसिल", "ठहरो, इंतज़ार करो"),
        "hr": ("stani, zaustavi, prestani", "otkaži, odustani, poništi", "čekaj, pričekaj"),
        "hu": ("állj, állj meg, hagyd abba", "mégse, mégsem, megszakítás", "várj"),
        "id": ("berhenti, hentikan", "batal, batalkan", "tunggu"),
        "it": ("ferma, fermati, basta, smetti", "annulla", "aspetta"),
        "ja": ("止まって, とまって, 止めて, とめて, やめて, ストップ, 停止", "キャンセル, 取り消し, 中止", "待って, まって, ちょっと待って"),
        "kn": ("ನಿಲ್ಲಿಸಿ, ನಿಲ್ಲಿಸು, ನಿಲ್ಲು", "ರದ್ದುಮಾಡಿ, ರದ್ದು ಮಾಡಿ", "ನಿರೀಕ್ಷಿಸಿ"),
        "ko": ("멈춰, 멈춰 줘, 멈춰줘, 멈추세요, 그만, 정지, 중지, 스톱", "취소, 취소해, 취소해 줘", "기다려, 기다려 줘, 잠깐, 잠깐만"),
        "mai": ("रुकू, रुकि जाउ", "रद्द करू", "प्रतीक्षा करू"),
        "ml": ("നിർത്തൂ, നിർത്തുക, നിർത്ത്", "റദ്ദാക്കൂ, റദ്ദാക്കുക", "കാത്തിരിക്കൂ, കാത്തിരിക്കുക"),
        "mr": ("थांबा, थांब, थांबवा", "रद्द करा, रद्द कर", "वाट पाहा"),
        "ms": ("berhenti, hentikan", "batal, batalkan", "tunggu"),
        "nb": ("stopp, stans", "avbryt", "vent"),
        "ne": ("रोक, रोक्नुहोस्, रोकिनुहोस्", "रद्द गर, रद्द गर्नुहोस्", "पर्ख, पर्खनुहोस्"),
        "nl": ("stoppen, hou op", "annuleer, annuleren", "wacht, wacht even"),
        "or": ("ଅଟକ, ଅଟକନ୍ତୁ", "ବାତିଲ କର, ବାତିଲ କରନ୍ତୁ", "ଅପେକ୍ଷା କର, ଅପେକ୍ଷା କରନ୍ତୁ"),
        "pa": ("ਰੁਕੋ, ਰੁਕ, ਰੁਕ ਜਾਓ", "ਰੱਦ ਕਰੋ", "ਉਡੀਕ ਕਰੋ, ਠਹਿਰੋ"),
        "pl": ("stój, zatrzymaj, zatrzymaj się, przestań", "anuluj", "czekaj, poczekaj, zaczekaj"),
        "pt": ("para, pare, parar", "cancela, cancele, cancelar", "espera, espere"),
        "ro": ("oprește, oprește-te", "anulează", "așteaptă, stai"),
        "ru": ("стоп, стой, остановись, хватит", "отмена, отмени, отменить", "подожди, подождите, погоди"),
        "sk": ("stoj, zastav, prestaň", "zruš, zrušiť", "počkaj, čakaj"),
        "sv": ("stopp, stanna, sluta", "avbryt", "vänta"),
        "ta": ("நிறுத்து, நிறுத்துங்கள், நில்", "ரத்து செய்", "காத்திரு, பொறு"),
        "te": ("ఆపు, ఆపండి, ఆగు, ఆగండి", "రద్దు చేయి, రద్దు చేయండి", "వేచి ఉండు, వేచి ఉండండి"),
        "th": ("หยุด, หยุดก่อน", "ยกเลิก", "รอ, รอก่อน, เดี๋ยวก่อน"),
        "tr": ("dur, durun, durdur", "iptal, iptal et, vazgeç", "bekle, bekleyin"),
        "uk": ("стоп, стій, зупинись, зупини, досить", "скасуй, скасувати, відміна", "зачекай, почекай, чекай"),
        "ur": ("رکو, رک جاؤ, رکیں, روکو", "منسوخ کرو, منسوخ کریں, کینسل", "انتظار کرو, ٹھہرو"),
        "vi": ("dừng, dừng lại, ngừng", "hủy, huỷ, hủy bỏ", "chờ, chờ đã, đợi, đợi đã, khoan"),
        "yue": chinese, "zh": chinese
    ]
}

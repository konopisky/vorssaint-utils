// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Intel Macs get one fan control: full speed for a limited time.
struct FanBoostFeatureStrings {
    /// Button that starts the session.
    let start: String
    /// Status while it runs, followed by the remaining time.
    let running: String
    let caption: String

    private init(startFormat: String, running: String, captionFormat: String) {
        let minutes = Int(FanControlPolicy.coolingDuration / 60)
        start = String(format: startFormat, minutes)
        self.running = running
        caption = String(format: captionFormat, minutes)
    }
}

extension FeatureStrings {
    static func fanBoost(_ language: AppLanguage) -> FanBoostFeatureStrings {
        switch language {
        case .enUS: return .enUS
        case .nl: return .nl
        case .ptBR: return .ptBR
        case .tr: return .tr
        case .ru: return .ru
        case .es: return .es
        case .sk: return .sk
        case .cs: return .cs
        case .de: return .de
        case .fr: return .fr
        case .it: return .it
        case .ja: return .ja
        case .ko: return .ko
        case .uk: return .uk
        case .zhHans: return .zhHans
        case .zhTW, .zhHK: return .zhTW
        case .ca: return .ca
        }
    }
}

extension FanBoostFeatureStrings {
    static let enUS = FanBoostFeatureStrings(
        startFormat: "Full speed for %d min", running: "Full speed",
        captionFormat: "Runs the fans at full speed for %d minutes, then returns them to system control. You can stop it sooner.")
    static let ptBR = FanBoostFeatureStrings(
        startFormat: "Velocidade máxima por %d min", running: "Velocidade máxima",
        captionFormat: "Mantém as ventoinhas na velocidade máxima por %d minutos e depois as devolve ao controle do sistema. Você pode parar antes.")
    static let tr = FanBoostFeatureStrings(
        startFormat: "%d dk tam hız", running: "Tam hız",
        captionFormat: "Fanları %d dakika tam hızda çalıştırır, ardından sistem denetimine döndürür. Daha erken durdurabilirsiniz.")
    static let ru = FanBoostFeatureStrings(
        startFormat: "Полная скорость на %d мин", running: "Полная скорость",
        captionFormat: "Вентиляторы работают на полной скорости %d минут, затем управление возвращается системе. Можно остановить раньше.")
    static let es = FanBoostFeatureStrings(
        startFormat: "Velocidad máxima durante %d min", running: "Velocidad máxima",
        captionFormat: "Pone los ventiladores a velocidad máxima durante %d minutos y luego los devuelve al control del sistema. Puedes detenerlo antes.")
    static let sk = FanBoostFeatureStrings(
        startFormat: "Na plný výkon na %d min", running: "Plný výkon",
        captionFormat: "Spustí ventilátory na plný výkon na %d minút a potom ich vráti systému. Môžete to ukončiť aj skôr.")
    static let de = FanBoostFeatureStrings(
        startFormat: "%d Min. volle Drehzahl", running: "Volle Drehzahl",
        captionFormat: "Lässt die Lüfter %d Minuten mit voller Drehzahl laufen und gibt sie dann an das System zurück. Vorzeitiges Beenden ist möglich.")
    static let fr = FanBoostFeatureStrings(
        startFormat: "Vitesse maximale pendant %d min", running: "Vitesse maximale",
        captionFormat: "Fait tourner les ventilateurs à la vitesse maximale pendant %d minutes, puis rend le contrôle au système. Vous pouvez arrêter avant.")
    static let it = FanBoostFeatureStrings(
        startFormat: "Velocità massima per %d min", running: "Velocità massima",
        captionFormat: "Fa girare le ventole alla velocità massima per %d minuti, poi restituisce il controllo al sistema. Puoi interrompere prima.")
    static let ja = FanBoostFeatureStrings(
        startFormat: "%d分間最大回転", running: "最大回転",
        captionFormat: "ファンを%d分間最大回転で動かし、その後システム制御に戻します。途中で停止できます。")
    static let ko = FanBoostFeatureStrings(
        startFormat: "%d분 동안 최대 속도", running: "최대 속도",
        captionFormat: "팬을 %d분 동안 최대 속도로 돌린 뒤 시스템 제어로 되돌립니다. 중간에 멈출 수 있습니다.")
    static let uk = FanBoostFeatureStrings(
        startFormat: "Повна швидкість на %d хв", running: "Повна швидкість",
        captionFormat: "Вентилятори працюють на повній швидкості %d хвилин, потім керування повертається системі. Можна зупинити раніше.")
    static let zhHans = FanBoostFeatureStrings(
        startFormat: "全速运行 %d 分钟", running: "全速运行",
        captionFormat: "让风扇全速运行 %d 分钟，然后恢复系统控制。可以提前停止。")
    static let zhTW = FanBoostFeatureStrings(
        startFormat: "全速運轉 %d 分鐘", running: "全速運轉",
        captionFormat: "讓風扇全速運轉 %d 分鐘，然後恢復系統控制。可以提前停止。")
    static let cs = FanBoostFeatureStrings(
        startFormat: "Plné otáčky na %d min", running: "Plné otáčky",
        captionFormat: "Pustí ventilátory na %d minut na plné otáčky a pak je vrátí systému. Ukončit to můžete i dřív.")
    static let nl = FanBoostFeatureStrings(
        startFormat: "%d min op volle snelheid", running: "Volle snelheid",
        captionFormat: "Laat de ventilatoren %d minuten op volle snelheid draaien en geeft ze daarna terug aan het systeem. Je kunt eerder stoppen.")
    static let ca = FanBoostFeatureStrings(
        startFormat: "Velocitat màxima durant %d min", running: "Velocitat màxima",
        captionFormat: "Fa girar els ventiladors a la velocitat màxima durant %d minuts i després els retorna al control del sistema. Pots aturar-ho abans.")
}

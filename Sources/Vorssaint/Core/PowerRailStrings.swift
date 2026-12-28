// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// CPU and GPU power come from the chips' supply rails (SMC PC0R / PG0R).
/// Every visible label says "rail" somewhere, so nobody reads it as the
/// chip's exact own consumption.
struct PowerRailFeatureStrings {
    /// Row, tile, menu bar and detail title.
    let cpuPower: String
    let gpuPower: String
    /// Short caption under the panel rows.
    let railCaption: String
    /// The detail's explanation of what the number is.
    let railNote: String
}

extension FeatureStrings {
    static func powerRails(_ language: AppLanguage) -> PowerRailFeatureStrings {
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

extension PowerRailFeatureStrings {
    static let enUS = PowerRailFeatureStrings(
        cpuPower: "CPU power",
        gpuPower: "GPU power",
        railCaption: "Supply rail",
        railNote: "Supply rail reading, not the chip’s exact own draw"
    )

    static let ptBR = PowerRailFeatureStrings(
        cpuPower: "Energia da CPU",
        gpuPower: "Energia da GPU",
        railCaption: "Linha de alimentação",
        railNote: "Leitura da linha de alimentação, não o consumo exato do chip"
    )

    static let tr = PowerRailFeatureStrings(
        cpuPower: "CPU gücü",
        gpuPower: "GPU gücü",
        railCaption: "Besleme hattı",
        railNote: "Besleme hattı ölçümü, çipin tam tüketimi değil"
    )

    static let ru = PowerRailFeatureStrings(
        cpuPower: "Питание CPU",
        gpuPower: "Питание GPU",
        railCaption: "Линия питания",
        railNote: "Показание линии питания, а не точное потребление самого чипа"
    )

    static let es = PowerRailFeatureStrings(
        cpuPower: "Energía de la CPU",
        gpuPower: "Energía de la GPU",
        railCaption: "Línea de alimentación",
        railNote: "Lectura de la línea de alimentación, no el consumo exacto del chip"
    )

    static let sk = PowerRailFeatureStrings(
        cpuPower: "Príkon CPU",
        gpuPower: "Príkon GPU",
        railCaption: "Napájacia vetva",
        railNote: "Meranie napájacej vetvy, nie presná spotreba samotného čipu"
    )

    static let de = PowerRailFeatureStrings(
        cpuPower: "CPU-Leistung",
        gpuPower: "GPU-Leistung",
        railCaption: "Versorgungsschiene",
        railNote: "Messung der Versorgungsschiene, nicht der genaue Verbrauch des Chips"
    )

    static let fr = PowerRailFeatureStrings(
        cpuPower: "Puissance CPU",
        gpuPower: "Puissance GPU",
        railCaption: "Ligne d’alimentation",
        railNote: "Mesure de la ligne d’alimentation, pas la consommation exacte de la puce"
    )

    static let it = PowerRailFeatureStrings(
        cpuPower: "Potenza CPU",
        gpuPower: "Potenza GPU",
        railCaption: "Linea di alimentazione",
        railNote: "Misura della linea di alimentazione, non il consumo esatto del chip"
    )

    static let ja = PowerRailFeatureStrings(
        cpuPower: "CPU電力",
        gpuPower: "GPU電力",
        railCaption: "電源レール",
        railNote: "電源レールの測定値で、チップ単体の正確な消費電力ではありません"
    )

    static let ko = PowerRailFeatureStrings(
        cpuPower: "CPU 전력",
        gpuPower: "GPU 전력",
        railCaption: "전원 레일",
        railNote: "전원 레일 측정값이며 칩 자체의 정확한 소비 전력이 아닙니다"
    )

    static let uk = PowerRailFeatureStrings(
        cpuPower: "Живлення CPU",
        gpuPower: "Живлення GPU",
        railCaption: "Лінія живлення",
        railNote: "Показник лінії живлення, а не точне споживання самого чипа"
    )

    static let zhHans = PowerRailFeatureStrings(
        cpuPower: "CPU 功率",
        gpuPower: "GPU 功率",
        railCaption: "供电轨",
        railNote: "供电轨读数，并非芯片本身的精确功耗"
    )

    static let zhTW = PowerRailFeatureStrings(
        cpuPower: "CPU 功率",
        gpuPower: "GPU 功率",
        railCaption: "供電軌",
        railNote: "供電軌讀數，並非晶片本身的精確功耗"
    )

    static let cs = PowerRailFeatureStrings(
        cpuPower: "Příkon CPU",
        gpuPower: "Příkon GPU",
        railCaption: "Napájecí větev",
        railNote: "Měření napájecí větve, ne přesná spotřeba samotného čipu"
    )

    static let nl = PowerRailFeatureStrings(
        cpuPower: "CPU-vermogen",
        gpuPower: "GPU-vermogen",
        railCaption: "Voedingslijn",
        railNote: "Meting van de voedingslijn, niet het exacte verbruik van de chip zelf"
    )

    static let ca = PowerRailFeatureStrings(
        cpuPower: "Potència de la CPU",
        gpuPower: "Potència de la GPU",
        railCaption: "Línia d’alimentació",
        railNote: "Lectura de la línia d’alimentació, no el consum exacte del xip"
    )
}

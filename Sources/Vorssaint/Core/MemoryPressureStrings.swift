// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The menu bar memory reading can measure RAM in use or the kernel's
/// memory pressure; these name the choice in Settings.
struct MemoryPressureFeatureStrings {
    /// Picker title on the Memory reading's card.
    let menuBarShows: String
    /// Share of RAM in use (the default reading).
    let usage: String
    /// The kernel's memory pressure.
    let pressure: String
}

extension FeatureStrings {
    static func memoryPressure(_ language: AppLanguage) -> MemoryPressureFeatureStrings {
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

extension MemoryPressureFeatureStrings {
    static let enUS = MemoryPressureFeatureStrings(menuBarShows: "Menu bar shows", usage: "Usage", pressure: "Pressure")
    static let ptBR = MemoryPressureFeatureStrings(menuBarShows: "Barra de menus mostra", usage: "Uso", pressure: "Pressão")
    static let tr = MemoryPressureFeatureStrings(menuBarShows: "Menü çubuğunda", usage: "Kullanım", pressure: "Basınç")
    static let ru = MemoryPressureFeatureStrings(menuBarShows: "В строке меню", usage: "Занятость", pressure: "Давление")
    static let es = MemoryPressureFeatureStrings(menuBarShows: "La barra de menús muestra", usage: "Uso", pressure: "Presión")
    static let sk = MemoryPressureFeatureStrings(menuBarShows: "Lišta zobrazuje", usage: "Využitie", pressure: "Zaťaženie")
    static let de = MemoryPressureFeatureStrings(menuBarShows: "Menüleiste zeigt", usage: "Belegung", pressure: "Speicherdruck")
    static let fr = MemoryPressureFeatureStrings(menuBarShows: "La barre des menus affiche", usage: "Utilisation", pressure: "Pression")
    static let it = MemoryPressureFeatureStrings(menuBarShows: "La barra dei menu mostra", usage: "Utilizzo", pressure: "Pressione")
    static let ja = MemoryPressureFeatureStrings(menuBarShows: "メニューバーの表示", usage: "使用率", pressure: "メモリプレッシャー")
    static let ko = MemoryPressureFeatureStrings(menuBarShows: "메뉴 막대 표시", usage: "사용량", pressure: "메모리 압력")
    static let uk = MemoryPressureFeatureStrings(menuBarShows: "У рядку меню", usage: "Зайнятість", pressure: "Тиск")
    static let zhHans = MemoryPressureFeatureStrings(menuBarShows: "菜单栏显示", usage: "使用率", pressure: "内存压力")
    static let zhTW = MemoryPressureFeatureStrings(menuBarShows: "選單列顯示", usage: "使用率", pressure: "記憶體壓力")
    static let cs = MemoryPressureFeatureStrings(menuBarShows: "V řádku nabídek", usage: "Využití", pressure: "Zatížení")
    static let nl = MemoryPressureFeatureStrings(menuBarShows: "Menubalk toont", usage: "Gebruik", pressure: "Druk")
    static let ca = MemoryPressureFeatureStrings(menuBarShows: "La barra de menús mostra", usage: "Ús", pressure: "Pressió")
}

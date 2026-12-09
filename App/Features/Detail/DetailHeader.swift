import SwiftUI
import ParcelKit
import ParcelAppCore

/// Nagłówek szczegółów: linia identyfikatora, znak przewoźnika z nazwą paczki i chipy właściwości.
struct DetailHeader: View {
    let detail: ParcelDetailModel

    private struct ChipItem: Identifiable {
        let id: String
        let text: String
    }

    private var number: String? {
        detail.facts.first { $0.id == "number" }?.value
    }

    /// Przewoźnik i numer przesyłki — drobna linia nad tytułem, jak identyfikator zgłoszenia.
    private var idText: String {
        var parts: [String] = [detail.carrier.displayName]
        if let number {
            parts.append(CodeFormat.grouped(number))
        }
        return parts.joined(separator: "  ·  ")
    }

    /// Fakty, które warto widzieć od razu, bez przewijania do tabeli danych.
    private var chipItems: [ChipItem] {
        var items: [ChipItem] = []
        for fact in detail.facts {
            switch fact.id {
            case "method":
                items.append(ChipItem(id: fact.id, text: fact.value))
            case "size":
                items.append(ChipItem(id: fact.id, text: L("Rozmiar \(fact.value)")))
            case "cod":
                items.append(ChipItem(id: fact.id, text: L("Pobranie \(fact.value)")))
            default:
                break
            }
        }
        return items
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            idLine
            HStack(alignment: .center, spacing: 12) {
                CarrierIcon(carrier: detail.carrier, size: 40)
                Text(detail.title)
                    .font(DSFont.title)
                    .foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            chips
            // Termin z karty odbioru albo z karty dostawy nie jest tu powtarzany.
            if detail.summaryCaption == nil, detail.deadlineText == nil, let value = detail.summaryValue {
                Text(value)
                    .font(DSFont.body)
                    .foregroundStyle(detail.isUrgent ? DS.red : DS.text2)
                    .contentTransition(.numericText())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var idLine: some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(detail.carrier.skin.accent)
                .frame(width: 3, height: 13)
            Text(idText)
                .font(DSFont.metaMono)
                .foregroundStyle(DS.text3)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(detail.carrier.displayName))
    }

    private var chips: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            PropertyChip {
                StatusRing(status: detail.status, direction: detail.direction, size: 15)
                Text(detail.statusText)
            }
            ForEach(detail.tags) { tag in
                PropertyChip {
                    Circle()
                        .fill(tag.color)
                        .frame(width: 7, height: 7)
                    Text(tag.name)
                }
            }
            if detail.direction == .outgoing {
                PropertyChip {
                    Image(systemName: "arrow.up.right")
                        .foregroundStyle(DS.text3)
                    Text(L("Wysłana"))
                }
            }
            ForEach(chipItems) { item in
                PropertyChip {
                    Text(item.text)
                }
            }
            if detail.isManual {
                PropertyChip {
                    Image(systemName: "number")
                        .foregroundStyle(DS.text3)
                    Text(L("Dodana ręcznie"))
                }
            }
            if detail.isHidden {
                PropertyChip {
                    Image(systemName: "eye.slash")
                        .foregroundStyle(DS.text3)
                    Text(L("Ukryta"))
                }
            }
        }
    }
}

/// Termin dostawy paczki w drodze: duża data i przebieg trasy.
struct DeliverySummaryCard: View {
    let caption: String
    let value: String
    var routeText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(caption)
                .font(DSFont.label)
                .foregroundStyle(DS.text3)
            Text(value)
                .font(Font.title2.weight(.semibold))
                .foregroundStyle(DS.text)
                .contentTransition(.numericText())
                .fixedSize(horizontal: false, vertical: true)
            if let routeText {
                Text(routeText)
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text2)
                    .lineLimit(2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }
}

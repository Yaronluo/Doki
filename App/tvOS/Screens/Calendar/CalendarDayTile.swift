import SwiftUI
import DokiCore
import DokiUI

/// Ultra-sleek single-line optical pill for the tvOS broadcast day strip,
/// docked cleanly along the seam below the 4K hero stage so it never obstructs
/// the upper-right hero artwork.
struct CalendarDayTile: View {
    let date: Date
    let count: Int
    let selected: Bool
    let focused: Bool
    let isToday: Bool
    var hasFollowed: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = Capsule()
        let accent = TVDesignTokens.accent(for: colorScheme)

        HStack(spacing: 8) {
            if isToday {
                Circle()
                    .fill(focused ? TVDesignTokens.focusText(for: colorScheme) : accent)
                    .frame(width: 7, height: 7)
            } else if hasFollowed {
                Circle()
                    .fill(accent)
                    .frame(width: 6, height: 6)
            }

            Text(isToday ? "今天" : weekday)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(labelColor.opacity(focused ? 0.85 : (selected ? 0.84 : 0.72)))
                .lineLimit(1)

            Text(dayNumber)
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(labelColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if focused {
                shape.fill(TVDesignTokens.focusFill(for: colorScheme))
            } else if selected {
                shape.fill(TVDesignTokens.selectedFill(for: colorScheme))
            } else if reduceTransparency {
                shape.fill(TVDesignTokens.surface1(for: colorScheme, reduceTransparency: true))
            } else {
                shape.fill(
                    colorScheme == .dark
                        ? Color.white.opacity(0.08)
                        : Color.black.opacity(0.055)
                )
            }
        }
        .overlay {
            if !focused {
                if selected {
                    shape.strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.28) : Color.clear,
                        lineWidth: 1
                    )
                } else {
                    shape.strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                        lineWidth: 1
                    )
                }
            }
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: colorScheme, focused: focused),
            radius: focused ? 18 : 0,
            y: focused ? 7 : 0
        )
        .contentShape(shape)
        .accessibilityHidden(true)
    }

    private var weekday: String {
        DokiDate.weekdayName(Calendar.current.component(.weekday, from: date))
    }

    private var dayNumber: String {
        let day = Calendar.current.component(.day, from: date)
        return "\(day)日"
    }

    private var labelColor: Color {
        if focused { return TVDesignTokens.focusText(for: colorScheme) }
        if selected { return .white }
        return colorScheme == .dark ? Color.white.opacity(0.92) : Color(dokiHex: "1D1D1F")
    }
}

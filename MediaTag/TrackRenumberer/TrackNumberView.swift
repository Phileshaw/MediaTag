//
//  TrackNumberView.swift
//  MediaTag
//
//  Created by Phil on 29/11/2026.
//
//  Modal sheet for specifying a starting track number and optional zero-padding,
//  plus TrackRenumberer which applies sequential numbers in current display order.
//


import SwiftUI

// MARK: - Renumber Sheet UI



struct TrackRenumberView: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var startNumber: Int
    @Binding var useLeadingZeros: Bool



    let onApply: (Int, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Renumber Tracks")
                .font(.headline)

            Form {
                TextField("Start Number", value: $startNumber, format: .number)
                    .frame(width: 120)

                Toggle("Leading Zeros", isOn: $useLeadingZeros)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()

                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Apply") {
                    let sanitizedStart = max(0, startNumber)
                    startNumber = sanitizedStart
                    onApply(sanitizedStart, useLeadingZeros)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .help("Applies track numbers to the files but does not save the changes to disk")
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}

// MARK: - Renumbering Logic

enum TrackRenumberer {
    static func defaultStartNumber(
            tracks: [TrackItem],
            selectedIDs: Set<UUID>,
            sortedOrder: [UUID]
        ) -> Int {
            let targetIDs = selectedIDs.isEmpty ? Set(tracks.map(\.id)) : selectedIDs
            let trackByID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })

            guard let firstID = sortedOrder.first(where: { targetIDs.contains($0) }),
                  let firstTrack = trackByID[firstID],
                  let rawNumber = firstTrack.trackNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let existingNumber = Int(rawNumber) else {
                return 1
            }

            return max(0, existingNumber)
        }
    
    static func apply(
        tracks: inout [TrackItem],
        selectedIDs: Set<UUID>,
        sortedOrder: [UUID],
        startNumber: Int,
        useLeadingZeros: Bool
    ) -> String {
        
        
        let safeStart = max(0, startNumber)
        let targetIDs = selectedIDs.isEmpty ? Set(tracks.map(\.id)) : selectedIDs
        let orderedTargets = sortedOrder.filter { targetIDs.contains($0) }

        guard !orderedTargets.isEmpty else {
            return "No tracks to renumber"
        }

        let highestNumber = safeStart + max(0, orderedTargets.count - 1)
        let width = useLeadingZeros ? max(2, String(highestNumber).count) : 1

        var numberStringByID: [UUID: String] = [:]
        for (index, id) in orderedTargets.enumerated() {
            let value = safeStart + index
            numberStringByID[id] = useLeadingZeros ? String(format: "%0\(width)d", value) : "\(value)"
        }

        for i in tracks.indices {
            guard let formattedNumber = numberStringByID[tracks[i].id] else { continue }
            tracks[i].trackNumber = formattedNumber
            tracks[i].trackNumberWidth = useLeadingZeros ? width : nil
            tracks[i].isDirty = true
        }

        let sample = useLeadingZeros ? String(format: "%0\(width)d", safeStart) : "\(safeStart)"
        let scopeLabel = selectedIDs.isEmpty ? "all \(orderedTargets.count) tracks" : "\(orderedTargets.count) selected tracks"
        return "Renumbered \(scopeLabel) starting at \(sample)"
    }
}



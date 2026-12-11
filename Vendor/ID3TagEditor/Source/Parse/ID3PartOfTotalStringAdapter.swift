//
//  ID3TrackPositionStringAdapter.swift
//
//  Created by Fabrizio Duroni on 08/03/2018.
//  2018 Fabrizio Duroni.
//

import Foundation

// Modified From ID3TagEditor to support raw string 11 Dec 2026

class ID3PartOfTotalStringAdapter: PartOfTotalStringAdapter {
    func adapt(partOfTotal: String) -> ID3FramePartOfTotal {
        let partOfTotalComponents = partOfTotal.components(separatedBy: "/")
        let part = getPartOfTotalFrom(partOfTotalComponents: partOfTotalComponents)
        let total = getTotalPartsFrom(partOfTotalComponents: partOfTotalComponents)
        let rawValue = shouldPreserveRawValue(partOfTotal, part: part, total: total) ? partOfTotal : nil
        return ID3FramePartOfTotal(part: part, total: total, rawValue: rawValue)
    }

    private func shouldPreserveRawValue(_ value: String, part: Int, total: Int?) -> Bool {
        guard !value.isEmpty else { return false }
        let canonicalNumeric = total.map { "\(part)/\($0)" } ?? "\(part)"
        return value != canonicalNumeric
    }

    private func getPartOfTotalFrom(partOfTotalComponents: [String]) -> Int {
        return Int(partOfTotalComponents[0]) ?? 0
    }

    private func getTotalPartsFrom(partOfTotalComponents: [String]) -> Int? {
        return partOfTotalComponents.count > 1 ? Int(partOfTotalComponents[1]) : nil
    }
}

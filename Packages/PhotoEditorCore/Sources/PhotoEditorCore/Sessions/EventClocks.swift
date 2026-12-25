import Foundation

/// O relógio de cada câmera. Com vários fotógrafos, quase sempre um deles está
/// adiantado ou atrasado, e as fotos do mesmo instante ficam longe umas das
/// outras. O evento guarda quanto somar à hora de cada câmera; a hora gravada
/// na foto nunca muda.
public extension ImportSession {
    /// Quanto somar à hora desta câmera, em segundos.
    func clock(of camera: CameraIdentity) -> Double { camera.primaryKey.flatMap { clocks[$0] } ?? 0 }

    /// Acerta os relógios (segundos a somar à hora de cada câmera) e põe as
    /// fotos na ordem em que aconteceram.
    mutating func setClocks(_ new: [String: Double]) {
        clocks = new.filter { $0.value != 0 }
        applyClocks()
        refreshSummary()
    }

    /// Passa os relógios para as fotos (as que acabaram de chegar também) e
    /// põe todas em ordem.
    mutating func applyClocks() {
        setOffsets()
        sortByTime()
    }

    /// As fotos acabaram de ser lidas do disco, na ordem em que foram salvas.
    internal mutating func opened() {
        setOffsets()
        if !isChronological { sortByTime() }
    }

    private mutating func setOffsets() {
        for index in photos.indices {
            let offset = clocks.isEmpty ? 0 : photos[index].analysis.map { clock(of: $0.camera) } ?? 0
            if photos[index].clockOffset != offset { photos[index].clockOffset = offset }
        }
    }

    /// As fotos na ordem em que foram tiradas, de todas as câmeras. No mesmo
    /// instante, fica a ordem em que chegaram. As que não têm hora (ou ainda
    /// não foram analisadas) vão para o fim.
    private mutating func sortByTime() {
        isChronological = true
        let dates = photos.map(\.takenAt)
        func isBefore(_ lhs: Int, _ rhs: Int) -> Bool {
            switch (dates[lhs], dates[rhs]) {
            case let (a?, b?): return a == b ? lhs < rhs : a < b
            case (nil, nil): return lhs < rhs
            case (nil, _): return false
            case (_, nil): return true
            }
        }
        // Quase sempre elas já estão em ordem.
        guard photos.indices.dropFirst().contains(where: { !isBefore($0 - 1, $0) }) else { return }
        photos = photos.indices.sorted(by: isBefore).map { photos[$0] }
    }
}

public extension Array where Element == SessionPhoto {
    /// As análises, com a hora já acertada pelo relógio de cada câmera.
    var analyses: [PhotoAnalysis] {
        compactMap { photo in
            guard var analysis = photo.analysis else { return nil }
            if photo.clockOffset != 0 { analysis.captureDate = photo.takenAt }
            return analysis
        }
    }
}

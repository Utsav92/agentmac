import Accelerate
import Foundation

enum SimilaritySearch {
    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let na = sqrt(vDSP.sumOfSquares(a)), nb = sqrt(vDSP.sumOfSquares(b))
        guard na > 0, nb > 0 else { return 0 }
        return vDSP.dot(a, b) / (na * nb)
    }
    /// Reciprocal rank fusion over ranked id lists.
    static func fuse(_ rankings: [[Int]], k: Double = 60) -> [(id: Int, score: Double)] {
        var scores: [Int: Double] = [:]
        for list in rankings {
            for (rank, id) in list.enumerated() { scores[id, default: 0] += 1 / (k + Double(rank + 1)) }
        }
        return scores.map { ($0.key, $0.value) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
    }
}

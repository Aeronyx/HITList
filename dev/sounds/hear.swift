import Foundation
import SoundAnalysis
import AVFoundation

// hear <wav>…: what Apple's own sound classifier (on this Mac, nothing sent anywhere) calls each file
final class Ear: NSObject, SNResultsObserving {
    var best: [String: Double] = [:]
    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let r = result as? SNClassificationResult else { return }
        for c in r.classifications { best[c.identifier] = max(best[c.identifier] ?? 0, c.confidence) }
    }
}
var args = Array(CommandLine.arguments.dropFirst())
let json = args.first == "-json"; if json { args.removeFirst() }
if args == ["-list"] {
    let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
    print(request.knownClassifications.joined(separator: " ")); exit(0)
}
for path in args {
    // padded with silence on both sides: the classifier hears a second at a time
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let rate = file.processingFormat.sampleRate, pad = AVAudioFrameCount(rate * 0.35)
    let whole = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(rate * 1.6))!
    whole.frameLength = whole.frameCapacity
    let samples = whole.floatChannelData![0]
    for i in 0..<Int(whole.frameLength) { samples[i] = 0 }
    let piece = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: piece)
    for i in 0..<Int(piece.frameLength) where i + Int(pad) < Int(whole.frameLength) { samples[i + Int(pad)] = piece.floatChannelData![0][i] }
    let analyzer = SNAudioStreamAnalyzer(format: file.processingFormat)
    let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
    request.windowDuration = CMTime(seconds: 0.975, preferredTimescale: 48_000)
    request.overlapFactor = 0.9
    let ear = Ear()
    try analyzer.add(request, withObserver: ear)
    analyzer.analyze(whole, atAudioFramePosition: 0)
    analyzer.completeAnalysis()
    if json {
        let line = try JSONSerialization.data(withJSONObject: ["file": path, "best": ear.best.filter { $0.value > 0.01 }])
        print(String(data: line, encoding: .utf8)!); continue
    }
    let top = ear.best.sorted { $0.value > $1.value }.prefix(9).map { "\($0.key) \(String(format: "%.2f", $0.value))" }
    print((path as NSString).lastPathComponent.padding(toLength: 18, withPad: " ", startingAt: 0), top.joined(separator: ", "))
}

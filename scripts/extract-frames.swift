#!/usr/bin/env swift
import AVFoundation
import AppKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count >= 4 else {
    fputs("usage: extract-frames.swift <video> <out-dir> <t1,t2,...>\n", stderr)
    exit(2)
}

let video = URL(fileURLWithPath: arguments[1])
guard FileManager.default.fileExists(atPath: video.path) else {
    fputs("video not found: \(video.path)\n", stderr)
    exit(2)
}

let output = URL(fileURLWithPath: arguments[2], isDirectory: true).standardizedFileURL
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    .appendingPathComponent(".local/artifacts", isDirectory: true)
    .standardizedFileURL
guard output.path == root.path || output.path.hasPrefix(root.path + "/") else {
    fputs("out-dir must stay under .local/artifacts\n", stderr)
    exit(2)
}

let times = arguments[3].split(separator: ",").compactMap { Double($0) }
guard !times.isEmpty, times.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
    fputs("timestamps must be a comma-separated list of nonnegative seconds\n", stderr)
    exit(2)
}

try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let asset = AVURLAsset(url: video)
let generator = AVAssetImageGenerator(asset: asset)
generator.appliesPreferredTrackTransform = true
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero

for value in times {
    let time = CMTime(seconds: value, preferredTimescale: 600)
    do {
        let image = try generator.copyCGImage(at: time, actualTime: nil)
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else { continue }
        let name = String(format: "frame-%05.1fs.png", value)
        try data.write(to: output.appendingPathComponent(name))
        print("wrote \(name)")
    } catch {
        fputs("frame \(value) error: \(error)\n", stderr)
    }
}

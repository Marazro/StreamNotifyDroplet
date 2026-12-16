//
//  StreamnotifyHarness.swift
//
//  Run with: droppykit run
//
//  Not named main.swift on purpose: Swift treats that name as top-level code,
//  which cannot coexist with @main.
//

import DroppyKit
import Foundation
import DroppyKitHarness
import Streamnotify

@main
struct StreamnotifyHarness: DropletHarnessApp {
    static func makeDroplet() -> any Droplet {
        // STREAMNOTIFY_SAMPLES=1 droppykit run -- --shots ./shots  draws sample streams.
        StreamnotifyDroplet.showsSampleStreams = ProcessInfo.processInfo.environment["STREAMNOTIFY_SAMPLES"] != nil
        return StreamnotifyDroplet()
    }
}

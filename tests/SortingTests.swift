// Which section the window puts a session in, given what its log, the app,
// GitHub and Haiku say. Each case is a session that was once shown in the
// wrong place (the commit that fixed it is in its name), or one that must
// keep showing where it does. All sessions, PRs and logs here are made up.

import Foundation

struct Case {
    let name: String
    // A made-up session log, written into a scratch folder; when set, what
    // the window reads from it replaces the five facts below.
    var log: ((FakeLog) -> Void)? = nil
    var activity: Activity = .idle
    var commandRunning = false
    var agentRunning = false
    // How many sessions it started still work.
    var startedWorking = 0
    var question: String? = nil
    var stopped: String? = nil
    // What the desktop app says about the last reply.
    var appStatus: AppStatus? = nil
    var needsAction: String? = nil
    // Haiku's answer for the last reply; nil while it's still being read.
    var effort: Effort? = nil
    // Haiku couldn't be asked (signed out, offline).
    var gradeFailed = false
    // An "Allow / Deny" prompt nobody answered, for this tool.
    var prompt: String? = nil
    // PR number -> "open", "merged", "failing" or "conflicts".
    var prs: [Int: String] = [:]
    let expected: String
}

// MARK: - Fake session logs

let scratch = NSTemporaryDirectory() + "blackroija-tests-\(ProcessInfo.processInfo.processIdentifier)"

/// A session log in the shape the desktop app writes, plus the files its
/// background jobs write to.
final class FakeLog {
    let id: String
    let path: String
    var subagents: String { "\(scratch)/\(id)/subagents" }
    private var lines: [String] = []
    private var counter = 0
    // How old the log looks; a turn that hasn't moved for 15 minutes stopped.
    var minutesOld: Double = 0

    init(_ id: String) {
        self.id = id
        path = "\(scratch)/\(id).jsonl"
        try? FileManager.default.createDirectory(atPath: subagents, withIntermediateDirectories: true)
    }

    private func add(_ object: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes)
        lines.append(String(decoding: data, as: UTF8.self))
    }

    private func uuid() -> String { counter += 1; return "\(id)-\(counter)" }

    func you(_ text: String) {
        add(["type": "user", "uuid": uuid(), "message": ["role": "user", "content": text]])
    }

    /// Your message sent with a note from the app, as a list of text parts
    /// (a button's answer often comes this way).
    func youWithNote(_ text: String) {
        add(["type": "user", "uuid": uuid(), "message": ["role": "user", "content": [
            ["type": "text", "text": "<system-reminder>\nLinked sessions now: none working.\n</system-reminder>\n\n"],
            ["type": "text", "text": text]]]])
    }

    /// Claude calls a tool; the turn goes on.
    func toolCall(_ name: String = "Bash", input: [String: Any] = [:]) {
        add(["type": "assistant", "uuid": uuid(), "message": [
            "role": "assistant", "stop_reason": "tool_use",
            "content": [["type": "tool_use", "id": uuid(), "name": name, "input": input]]]])
    }

    func toolResult(_ text: String, _ result: [String: Any] = [:]) {
        add(["type": "user", "uuid": uuid(), "toolUseResult": result,
             "message": ["role": "user", "content": [["type": "tool_result", "content": text]]]])
    }

    func apiRequest() { add(["type": "api-request"]) }

    /// Claude's closing reply: its turn ends.
    func reply(_ text: String) {
        apiRequest()
        add(["type": "assistant", "uuid": uuid(), "message": [
            "role": "assistant", "stop_reason": "end_turn", "content": [["type": "text", "text": text]]]])
    }

    /// A command started in the background, writing to its output file.
    /// `heldOpen`: its shell still has the output file open, as a command
    /// that prints nothing until it ends does.
    func startCommand(_ task: String, outputMinutesOld: Double = 0, heldOpen: Bool = false) {
        toolCall()
        let file = "\(scratch)/\(id)-\(task).output"
        touch(file, minutesOld: outputMinutesOld)
        if heldOpen, let handle = FileHandle(forWritingAtPath: file) { FakeLog.openFiles.append(handle) }
        toolResult("Command running in background. Output is being written to: \(file)", ["backgroundTaskId": task])
    }
    nonisolated(unsafe) static var openFiles: [FileHandle] = []

    /// A watch (Monitor) on CI or a review bot, started `minutesAgo` with a
    /// time limit of `limitMinutes`. It writes no file until something happens.
    func startWatch(_ task: String, minutesAgo: Double = 0, limitMinutes: Double = 30) {
        toolCall("Monitor")
        let at = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-minutesAgo * 60))
        add(["type": "user", "uuid": uuid(), "timestamp": at,
             "toolUseResult": ["taskId": task, "timeoutMs": limitMinutes * 60_000, "persistent": false],
             "message": ["role": "user", "content": [["type": "tool_result", "content": "Monitor started (task \(task))."]]]])
    }

    /// Something the watch saw: it wakes the session, but the watch goes on.
    func watchEvent(_ task: String, _ event: String) {
        you("<task-notification><task-id>\(task)</task-id><summary>Monitor event: \"PR 101 review\"</summary><event>\(event)</event></task-notification>")
    }

    /// A helper agent started in the background, writing to its own log.
    func startAgent(_ agent: String, logMinutesOld: Double = 0) {
        toolCall("Agent")
        toolResult("Async agent launched successfully.", ["isAsync": true, "agentId": agent])
        agentWrites(agent, minutesOld: logMinutesOld)
    }

    func agentWrites(_ agent: String, minutesOld: Double = 0) {
        touch("\(subagents)/agent-\(agent).jsonl", minutesOld: minutesOld)
    }

    /// The agent's own record, which says whether it runs in the background.
    func agentRecord(_ agent: String, finished: Bool) {
        let meta: [String: Any] = ["requestShape": "background", "finished": finished]
        FileManager.default.createFile(atPath: "\(subagents)/agent-\(agent).meta.json",
                                       contents: try! JSONSerialization.data(withJSONObject: meta))
    }

    /// The notice a finished background job sends, which wakes the session.
    func finished(_ task: String, extra: String = "") {
        you("<task-notification><task-id>\(task)</task-id><status>completed</status>\(extra)</task-notification>")
    }

    /// A big tool result, like a few screenshots, that pushes what came
    /// before it out of the part of the log the window reads.
    func bigResult() {
        toolCall("Read")
        toolResult(String(repeating: "x", count: 700 * 1024))
    }

    func write() {
        FileManager.default.createFile(atPath: path, contents: Data(lines.joined(separator: "\n").utf8))
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-minutesOld * 60)],
                                               ofItemAtPath: path)
    }

    private func touch(_ file: String, minutesOld: Double) {
        FileManager.default.createFile(atPath: file, contents: Data("…".utf8))
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-minutesOld * 60)],
                                               ofItemAtPath: file)
    }
}

// MARK: - Sorting one session

let repo = "Example/app"

func section(_ c: Case, index: Int) -> String {
    var transcript: TranscriptState
    if let build = c.log {
        let log = FakeLog("session\(index)")
        build(log)
        log.write()
        transcript = TranscriptReader.parse(path: log.path, cliSessionId: log.id).0
    } else {
        transcript = TranscriptState(activity: c.activity,
                                     reply: c.activity == .idle ? LastReply(id: "r1", text: "made up") : nil,
                                     commandRunning: c.commandRunning, agentRunning: c.agentRunning,
                                     question: c.question, stopped: c.stopped)
    }
    let state = classify(
        transcript,
        askAppStatus: { c.appStatus },
        needsAction: c.needsAction,
        askGrade: {
            guard let reply = transcript.reply else { return .none }
            if c.gradeFailed { return .failed("Failed to authenticate") }
            return c.effort.map { .graded(Grade(replyId: reply.id, need: "", effort: $0)) } ?? .grading
        },
        prompt: c.prompt,
        startedWorking: c.startedWorking)
    var problems: [String: String] = [:]
    let prs = c.prs.sorted { $0.key < $1.key }.map { number, state in
        let pr = SessionPR(number: number, repo: repo, state: state == "merged" ? "MERGED" : "OPEN")
        if state == "failing" || state == "conflicts" { problems[pr.key] = state }
        return pr
    }
    let session = Session(
        id: "s\(index)", title: "Made-up session", project: "app",
        activity: state.activity, lastActivity: Date(), prs: prs, grade: state.grade,
        question: state.question, appStatus: state.appStatus,
        stopped: state.question == nil ? transcript.stopped : nil,
        commandRunning: transcript.commandRunning)
    let g = arrange([session], now: Date(), problems: problems)
    if !g.stuck.isEmpty { return "Stuck" }
    if !g.answer.isEmpty || !g.needsYou.isEmpty { return "Needs you" }
    if !g.working.isEmpty { return "Working" }
    if !g.quiet.isEmpty { return "Waiting" }
    return "hidden"
}

// MARK: - Cases

let cases: [Case] = [
    // From what the app, GitHub and Haiku say.
    Case(name: "Waits on its own background test run while another of its PRs fails (7ab74d5)",
         commandRunning: true, effort: .waiting, prs: [101: "open", 102: "failing"],
         expected: "Waiting"),
    Case(name: "Idle, asks nothing, with a PR failing its checks",
         effort: .nothing, prs: [101: "failing"],
         expected: "Stuck"),
    Case(name: "Idle, waits on nothing it runs, with a PR failing its checks",
         effort: .waiting, prs: [101: "failing"],
         expected: "Stuck"),
    Case(name: "Asks you to test something while its PR fails: on you, not stuck (1fef257)",
         effort: .handsOn, prs: [101: "failing"],
         expected: "Needs you"),
    Case(name: "Ready for review while its PR fails: on you, not stuck (1fef257)",
         appStatus: .reviewReady("Test it on your phone"), prs: [101: "failing"],
         expected: "Needs you"),
    Case(name: "Done, with a PR that only has merge conflicts (9160529)",
         appStatus: .finished, prs: [101: "conflicts"],
         expected: "Needs you"),
    Case(name: "Waiting, with a PR that only has merge conflicts (9160529)",
         effort: .waiting, prs: [101: "conflicts"],
         expected: "Waiting"),
    Case(name: "Background command running and the reply asks nothing: a test run",
         commandRunning: true, effort: .nothing,
         expected: "Working"),
    Case(name: "Background command running but the reply asks you to run a command (41fd4a7)",
         commandRunning: true, effort: .handsOn,
         expected: "Needs you"),
    Case(name: "PR up for review while its own background command still watches the checks and review bot",
         commandRunning: true, effort: .review, prs: [101: "open"],
         expected: "Waiting"),
    Case(name: "PR up for review and nothing runs for it: on you",
         effort: .review, prs: [101: "open"],
         expected: "Needs you"),
    Case(name: "Background command running and the reply only waits on CI",
         commandRunning: true, effort: .waiting,
         expected: "Waiting"),
    Case(name: "Helper agent working and the reply asks nothing",
         agentRunning: true, effort: .nothing,
         expected: "Working"),
    Case(name: "Helper agent working and the reply only waits",
         agentRunning: true, effort: .waiting, prs: [101: "conflicts"],
         expected: "Working"),
    Case(name: "Helper agent working but the reply asks you something (a2b2f54)",
         agentRunning: true, effort: .reply,
         expected: "Needs you"),
    Case(name: "Helper agent working and Haiku couldn't read the reply",
         agentRunning: true, gradeFailed: true,
         expected: "Working"),
    Case(name: "Helper agent working but the app says it's blocked on you",
         agentRunning: true, appStatus: .blocked("Pick a name"),
         expected: "Needs you"),
    Case(name: "Helper agent working, ready for review with nothing for you to do (18f7467)",
         agentRunning: true, appStatus: .reviewReady("PR open"), needsAction: "",
         expected: "Working"),
    Case(name: "Unanswered Allow / Deny prompt while a helper agent works (509e4d8)",
         agentRunning: true, effort: .waiting, prompt: "Bash",
         expected: "Needs you"),
    Case(name: "Sessions it started still work and the app says it finished",
         startedWorking: 2, appStatus: .finished,
         expected: "Waiting"),
    Case(name: "A session it started still works and its reply asks nothing",
         startedWorking: 1, effort: .nothing,
         expected: "Waiting"),
    Case(name: "A session it started still works, ready for review with nothing for you to do",
         startedWorking: 1, appStatus: .reviewReady("Sessions started"), needsAction: "",
         expected: "Waiting"),
    Case(name: "A session it started still works and its reply asks you something",
         startedWorking: 1, effort: .click,
         expected: "Waiting"),
    Case(name: "A session it started still works and the app says it's blocked on you",
         startedWorking: 1, appStatus: .blocked("Pick a name"),
         expected: "Waiting"),
    Case(name: "A session it started still works but a question card waits",
         startedWorking: 1, question: "Which name?",
         expected: "Needs you"),
    Case(name: "A session it started still works but an Allow / Deny prompt is unanswered",
         startedWorking: 1, effort: .nothing, prompt: "Bash",
         expected: "Needs you"),
    Case(name: "Done and asks nothing: it waits for you to archive it",
         effort: .nothing,
         expected: "Needs you"),
    Case(name: "The app says it finished: you check it and archive it (a3f9016)",
         appStatus: .finished,
         expected: "Needs you"),
    Case(name: "Turn stopped without finishing",
         stopped: "Stopped mid-turn",
         expected: "Stuck"),
    Case(name: "Working session",
         activity: .working,
         expected: "Working"),

    // From a made-up session log.
    Case(name: "Log: helper agent restarted by a message after its first finished notice (61151ee)",
         log: { l in
             l.you("Fix the flaky test"); l.startAgent("a1"); l.finished("a1")
             l.toolCall("SendMessage"); l.toolResult("Agent resumed.", ["resumedAgentId": "a1"])
             l.reply("I sent the helper agent a follow-up and will report back when it's done.")
         },
         effort: .waiting, prs: [101: "conflicts"],
         expected: "Working"),
    Case(name: "Log: helper agent's finished notice says it may resume on its own (ec9d523)",
         log: { l in
             l.you("Rebase the PR"); l.startAgent("a1")
             l.finished("a1", extra: "<note>Stopped with background work of its own still running; it may resume on its own and notify again.</note>")
             l.reply("The rebase is still running in the helper agent.")
         },
         effort: .nothing,
         expected: "Working"),
    Case(name: "Log: a helper's finished notice after the last reply starts no new turn (eccac78)",
         log: { l in
             l.you("Check the status line"); l.startAgent("a1", logMinutesOld: 30)
             l.reply("Two questions: should the line say 'idle' or 'waiting'? And should I run the checks now?")
             l.finished("a1")
         },
         effort: .reply,
         expected: "Needs you"),
    Case(name: "Log: helper agent's start is outside the part read, a message is queued for it (18f7467)",
         log: { l in
             l.you("Review the PR"); l.startAgent("a1"); l.bigResult()
             l.toolCall("SendMessage"); l.toolResult("Message queued for delivery to a1 at its next tool round.")
             l.reply("The helper agent is still reviewing; I'll report back.")
         },
         appStatus: .reviewReady("PR open"), needsAction: "", prs: [101: "conflicts"],
         expected: "Working"),
    Case(name: "Log: big screenshots pushed the helper agent's start out, its record says it runs (25287e4)",
         log: { l in
             l.you("Re-check the page"); l.startAgent("a1"); l.agentRecord("a1", finished: false)
             l.bigResult(); l.bigResult()
             l.reply("A helper agent is re-checking the page in the background.")
         },
         effort: .nothing,
         expected: "Working"),
    Case(name: "Log: helper agent's record says finished: not running",
         log: { l in
             l.you("Re-check the page"); l.startAgent("a1"); l.agentRecord("a1", finished: true)
             l.bigResult(); l.bigResult()
             l.reply("Done: the page looks right. Archive this when you've checked it.")
         },
         effort: .nothing,
         expected: "Needs you"),
    Case(name: "Log: background test run still writing, reply only waits on it (7ab74d5)",
         log: { l in
             l.you("Merge both"); l.startCommand("b1")
             l.reply("The full browser tests are running (about 10 minutes). After they pass I'll merge.")
         },
         effort: .waiting, prs: [101: "open", 102: "failing"],
         expected: "Waiting"),
    Case(name: "Log: background command whose output stopped 20 minutes ago doesn't count",
         log: { l in
             l.you("Start the dev server"); l.startCommand("b1", outputMinutesOld: 20)
             l.reply("The dev server is up. Open the page and tell me if the button shows.")
         },
         effort: .handsOn,
         expected: "Needs you"),
    Case(name: "Log: background command silent for 20 minutes but still running keeps a waiting session under Waiting",
         log: { l in
             l.you("Find which folders hold the damaged files"); l.startCommand("b1", outputMinutesOld: 20, heldOpen: true)
             l.reply("The corrected lookup is running (about 40 minutes). I'll report by folder when it ends.")
         },
         appStatus: .reviewReady("corrected lookup running"),
         effort: .waiting,
         expected: "Waiting"),
    Case(name: "Log: a server it left on for you, quiet for 50 minutes, isn't work in progress",
         log: { l in
             l.you("Run the model on the other machine so I can try it"); l.startCommand("b1", outputMinutesOld: 50, heldOpen: true)
             l.reply("The model is running, so you can try it. Want a command that starts and stops it?")
         },
         appStatus: .finished,
         effort: .nothing,
         expected: "Needs you"),
    Case(name: "Log: background command silent for 20 minutes and closed doesn't count",
         log: { l in
             l.you("Find which folders hold the damaged files"); l.startCommand("b1", outputMinutesOld: 20)
             l.reply("The corrected lookup is running (about 40 minutes). I'll report by folder when it ends.")
         },
         appStatus: .reviewReady("corrected lookup running"),
         effort: .waiting,
         expected: "Needs you"),
    Case(name: "Log: background command that sent its finished notice doesn't count",
         log: { l in
             l.you("Run the tests"); l.startCommand("b1"); l.finished("b1")
             l.reply("All tests pass. Say merge and I'll merge it.")
         },
         effort: .click,
         expected: "Needs you"),
    Case(name: "Log: a watch on the review bot keeps a session that waits on it under Waiting",
         log: { l in
             l.you("Get the review done"); l.startWatch("m1", minutesAgo: 5)
             l.reply("The review bot hasn't reviewed the latest commit yet. I'm watching for it and will report when it's in.")
         },
         appStatus: .reviewReady("watching for the review bot"),
         effort: .waiting, prs: [101: "open"],
         expected: "Waiting"),
    Case(name: "Log: a watch still runs after an event it saw",
         log: { l in
             l.you("Get the review done"); l.startWatch("m1", minutesAgo: 5)
             l.watchEvent("m1", "checks: pass")
             l.reply("Checks pass. Still watching for the review bot.")
         },
         appStatus: .reviewReady("watching for the review bot"),
         effort: .waiting, prs: [101: "open"],
         expected: "Waiting"),
    Case(name: "Log: a watch past its time limit doesn't count",
         log: { l in
             l.you("Get the review done"); l.startWatch("m1", minutesAgo: 40)
             l.reply("The review bot hasn't reviewed the latest commit yet. I'm watching for it and will report when it's in.")
         },
         appStatus: .reviewReady("watching for the review bot"),
         effort: .waiting, prs: [101: "open"],
         expected: "Needs you"),
    Case(name: "Log: a watch that said it expired doesn't count",
         log: { l in
             l.you("Get the review done"); l.startWatch("m1", minutesAgo: 5)
             l.watchEvent("m1", "[Monitor expired after 30m with no events delivered.]")
             l.reply("The review bot hasn't reviewed the latest commit yet. I'm watching for it and will report when it's in.")
         },
         appStatus: .reviewReady("watching for the review bot"),
         effort: .waiting, prs: [101: "open"],
         expected: "Needs you"),
    Case(name: "Log: a question card nobody answered",
         log: { l in
             l.you("Add the setting")
             l.toolCall("AskUserQuestion", input: ["questions": [["question": "Which default?"]]])
         },
         expected: "Needs you"),
    Case(name: "Log: turn hasn't moved for 20 minutes without a reply",
         log: { l in
             l.you("Fix it"); l.toolCall(); l.minutesOld = 20
         },
         expected: "Stuck"),
    Case(name: "Log: turn hasn't moved for 20 minutes, but its helper agent still writes",
         log: { l in
             l.you("Fix it"); l.startAgent("a1"); l.toolCall(); l.minutesOld = 20
         },
         expected: "Working"),
    Case(name: "Log: you pressed stop: it waits on you, nothing is broken",
         log: { l in
             l.you("Fix it"); l.toolCall(); l.you("[Request interrupted by user]"); l.minutesOld = 20
         },
         expected: "Needs you"),
]

@main
enum SortingTests {
    static func main() {
        defer { try? FileManager.default.removeItem(atPath: scratch) }
        var failed = 0
        for (i, c) in cases.enumerated() {
            let got = section(c, index: i)
            if got == c.expected {
                print("ok    \(c.name)")
            } else {
                failed += 1
                print("FAIL  \(c.name): shows under \(got), should be \(c.expected)")
            }
        }
        // A row's PR: the session's task was the second PR, stacked on an
        // older one that got closed.
        let closedBase = SessionPR(number: 201, repo: repo, state: "CLOSED")
        let ownMerged = SessionPR(number: 202, repo: repo, state: "MERGED", own: true)
        let ownOpen = SessionPR(number: 203, repo: repo, state: "OPEN", own: true)
        let rows: [(name: String, prs: [SessionPR], expected: [Int])] = [
            ("With no PR open, the row names the PR the session opened, not an older closed one it built on",
             [closedBase, ownMerged], [202]),
            ("With no PR open, the row names every PR the session opened",
             [ownMerged, closedBase, SessionPR(number: 205, repo: repo, state: "CLOSED", own: true)], [202, 205]),
            ("With no PR open and none the session opened, the row names the first one",
             [closedBase, SessionPR(number: 204, repo: repo, state: "MERGED")], [201]),
            ("An open PR hides the closed and merged ones",
             [closedBase, ownMerged, ownOpen], [203]),
        ]
        for row in rows {
            let got = prsToShow(row.prs).map(\.number)
            if got == row.expected {
                print("ok    \(row.name)")
            } else {
                failed += 1
                print("FAIL  \(row.name): names \(got), should be \(row.expected)")
            }
        }
        // Hiding old sessions counts days you worked, not calendar days.
        let now = Date()
        let day: TimeInterval = 24 * 3600
        func idle(_ id: String, daysAgo: Double, opened: Double? = nil) -> Session {
            Session(id: id, title: "Made-up \(id)", project: "app", activity: .idle,
                    lastActivity: now.addingTimeInterval(-daysAgo * day),
                    lastOpened: opened.map { now.addingTimeInterval(-$0 * day) },
                    prs: [], grade: .none, appStatus: .finished)
        }
        // A session you opened on each of the given days ago.
        func worked(_ days: [Double]) -> [Session] {
            days.enumerated().map { idle("opened\($0.offset)", daysAgo: $0.element, opened: $0.element) }
        }
        let scheduled = (0..<20).map { idle("run\($0)", daysAgo: Double($0)) }
        let fresh: [(name: String, sessions: [Session], target: Session, shown: Bool)] = [
            ("After two weeks away, a session from before the break still shows",
             worked([0, 15, 16, 17, 18, 19, 20]), idle("target", daysAgo: 16), true),
            ("A session idle since before your last 7 worked days is hidden",
             worked([0, 15, 16, 17, 18, 19, 20]), idle("target", daysAgo: 21), false),
            ("Scheduled runs nobody opened don't count as days you worked",
             worked([0, 15, 16, 17, 18, 19, 20]) + scheduled, idle("target", daysAgo: 16), true),
            ("Working every day still keeps a full calendar week",
             worked([0, 1, 2, 3, 4, 5, 6, 7, 8]), idle("target", daysAgo: 6.5), true),
            ("Working every day hides a session idle for over a week",
             worked([0, 1, 2, 3, 4, 5, 6, 7, 8]), idle("target", daysAgo: 8), false),
        ]
        for f in fresh {
            let g = arrange(f.sessions + [f.target], now: now)
            let got = (g.needsYou + g.answer + g.quiet + g.working).contains { $0.id == "target" }
            if got == f.shown {
                print("ok    \(f.name)")
            } else {
                failed += 1
                print("FAIL  \(f.name): \(got ? "shown" : "hidden"), should be \(f.shown ? "shown" : "hidden")")
            }
        }
        // Runs of the same scheduled task share one row.
        func run(_ id: String, _ title: String, prs: [SessionPR] = [], blocked: Bool = false) -> Session {
            Session(id: id, title: title, project: "app", activity: .idle, lastActivity: now, prs: prs,
                    grade: .none, question: blocked ? "Pick one" : nil, appStatus: .finished)
        }
        let merges: [(name: String, list: [Session], expected: [String])] = [
            ("Runs with the same title share one row, the newest, with the older runs folded under it",
             [run("a1", "Daily check"), run("b1", "Other task"), run("a2", "Daily check"), run("a3", "Daily check")],
             ["a1×3,a2,a3", "b1×1"]),
            ("A run with a PR keeps its own row",
             [run("a1", "Daily check"), run("a2", "Daily check", prs: [SessionPR(number: 301, repo: repo, state: "OPEN")])],
             ["a1×1", "a2×1"]),
            ("A run that waits on your answer shows on the row, ahead of newer runs",
             [run("a1", "Daily check"), run("a2", "Daily check", blocked: true), run("a3", "Daily check")],
             ["a2×3,a1,a3"]),
        ]
        for m in merges {
            let got = mergeRepeats(m.list).map { "\($0.session.id)×\($0.count)" + $0.older.map { ",\($0.id)" }.joined() }
            if got == m.expected {
                print("ok    \(m.name)")
            } else {
                failed += 1
                print("FAIL  \(m.name): rows \(got), should be \(m.expected)")
            }
        }
        // A snoozed session leaves the list until its time, or until it
        // finishes something new.
        let hour: TimeInterval = 3600
        func snoozed(_ name: String, activity: Activity = .idle, activeSince: TimeInterval = 0,
                     until: TimeInterval = hour, expected: String)
            -> (name: String, session: Session, snoozes: [String: Snooze], expected: String) {
            let snoozedAt = now.addingTimeInterval(-2 * hour)
            let s = Session(id: "z", title: "Made-up snoozed", project: "app", activity: activity,
                            lastActivity: snoozedAt.addingTimeInterval(activeSince), prs: [],
                            grade: .none, appStatus: .finished)
            return (name, s, ["z": Snooze(until: now.addingTimeInterval(until), activity: snoozedAt)], expected)
        }
        let snoozes: [(name: String, session: Session, snoozes: [String: Snooze], expected: String)] = [
            snoozed("A snoozed session is hidden until its time", expected: "snoozed"),
            snoozed("A snoozed session comes back once its time passes", until: -60, expected: "shown"),
            snoozed("A snoozed session comes back when it replies again", activeSince: hour, expected: "shown"),
            snoozed("A snoozed session that works again stays snoozed until it replies",
                    activity: .working, activeSince: hour, expected: "snoozed"),
        ]
        for z in snoozes {
            let g = arrange([z.session], now: now, snoozes: z.snoozes)
            let shown = (g.needsYou + g.answer + g.quiet + g.working).contains { $0.id == "z" }
            let got = g.snoozed.contains { $0.id == "z" } ? (shown ? "both" : "snoozed") : (shown ? "shown" : "hidden")
            if got == z.expected {
                print("ok    \(z.name)")
            } else {
                failed += 1
                print("FAIL  \(z.name): \(got), should be \(z.expected)")
            }
        }
        // A snoozed project: its sessions and PRs leave the window until its
        // time, whatever they do, except one waiting on your answer. When it
        // ends, the sessions it hid come back however old they are.
        func inProject(_ id: String, project: String = "side-app", daysAgo: Double = 0, activity: Activity = .idle,
                       question: String? = nil, prs: [SessionPR] = []) -> Session {
            var s = Session(id: id, title: "Made-up \(id)", project: project, activity: activity,
                            lastActivity: now.addingTimeInterval(-daysAgo * day), prs: prs,
                            grade: .none, appStatus: .finished)
            s.question = question
            return s
        }
        func projectSnoozed(until: TimeInterval, sessions: [String] = ["p"]) -> [String: ProjectSnooze] {
            ["side-app": ProjectSnooze(until: now.addingTimeInterval(until), sessions: sessions)]
        }
        let projects: [(name: String, session: Session, snoozes: [String: ProjectSnooze], expected: String)] = [
            ("A session of a snoozed project is hidden under that project",
             inProject("p"), projectSnoozed(until: hour), "snoozed"),
            ("A session of a snoozed project that replies again stays hidden",
             inProject("p", daysAgo: -0.01), projectSnoozed(until: hour), "snoozed"),
            ("A session of a snoozed project that works stays hidden",
             inProject("p", activity: .working), projectSnoozed(until: hour), "snoozed"),
            ("A new session of a snoozed project is hidden too",
             inProject("new"), projectSnoozed(until: hour), "snoozed"),
            ("A session of a snoozed project waiting on your answer still shows",
             inProject("p", question: "Made-up question?"), projectSnoozed(until: hour), "shown"),
            ("Another project's session still shows",
             inProject("p", project: "main-app"), projectSnoozed(until: hour), "shown"),
            ("An old session a project snooze hid comes back when it ends",
             inProject("p", daysAgo: 30), projectSnoozed(until: -hour), "shown"),
            ("An old session the project snooze didn't hide stays out of sight",
             inProject("other", daysAgo: 30), projectSnoozed(until: -hour), "hidden"),
            ("A session back from a project snooze leaves once you worked 7 days since",
             inProject("p", daysAgo: 30), projectSnoozed(until: -8 * day), "hidden"),
        ]
        for p in projects {
            let g = arrange([p.session], now: now, projectSnoozes: p.snoozes)
            let shown = (g.needsYou + g.answer + g.quiet + g.working + g.stuck.map(\.session)).contains { $0.id == p.session.id }
            let underProject = g.snoozedProjects.contains { $0.sessions.contains { $0.id == p.session.id } }
            let got = underProject ? (shown ? "both" : "snoozed") : (shown ? "shown" : "hidden")
            if got == p.expected {
                print("ok    \(p.name)")
            } else {
                failed += 1
                print("FAIL  \(p.name): \(got), should be \(p.expected)")
            }
        }
        // ... and its PRs leave the PR list.
        let sidePR = SessionPR(number: 401, repo: repo, state: "OPEN")
        let openPR = OpenPR(number: 401, title: "Made-up PR", isDraft: false, mergeable: "MERGEABLE",
                            mergeStateStatus: "CLEAN", statusCheckRollup: [], baseRefName: "main", author: nil,
                            webURL: "", repo: repo, keys: [sidePR.key])
        let prCases: [(name: String, snoozes: [String: ProjectSnooze], shown: Bool)] = [
            ("A snoozed project's PR leaves the PR list", projectSnoozed(until: hour), false),
            ("A project's PR is back once its snooze ends", projectSnoozed(until: -hour), true),
        ]
        for c in prCases {
            let queue = MergeQueue([openPR], sessions: [inProject("p", prs: [sidePR])], projectSnoozes: c.snoozes, now: now)
            let repos = prRepoList([inProject("p", prs: [sidePR])], projectSnoozes: c.snoozes, now: now)
            let got = !queue.shown.isEmpty
            if got == c.shown && repos.isEmpty == !c.shown {
                print("ok    \(c.name)")
            } else {
                failed += 1
                print("FAIL  \(c.name): \(got ? "listed" : "not listed"), should be \(c.shown ? "listed" : "not listed")")
            }
        }
        // A session you moved to Waiting stays there until it does something new.
        func moved(_ name: String, activity: Activity = .idle, activeSince: TimeInterval = 0, question: String? = nil,
                   expected: String) -> (name: String, session: Session, expected: String) {
            let movedAt = now.addingTimeInterval(-2 * hour)
            var s = Session(id: "w", title: "Made-up moved", project: "app", activity: activity,
                            lastActivity: movedAt.addingTimeInterval(activeSince), prs: [],
                            grade: .none, appStatus: .finished)
            s.question = question
            return (name, s, expected)
        }
        let waits: [(name: String, session: Session, expected: String)] = [
            moved("A session moved to Waiting shows there", expected: "waiting"),
            moved("A session with an open question moved to Waiting shows there",
                  question: "Made-up question?", expected: "waiting"),
            moved("A session moved to Waiting comes back when it replies again", activeSince: hour, expected: "needs you"),
            moved("A session moved to Waiting that works again shows as working",
                  activity: .working, activeSince: hour, expected: "working"),
        ]
        for w in waits {
            let g = arrange([w.session], now: now, waiting: ["w": now.addingTimeInterval(-2 * hour)])
            let got = g.quiet.contains { $0.id == "w" } ? "waiting"
                : g.working.contains { $0.id == "w" } ? "working"
                : (g.needsYou + g.answer).contains { $0.id == "w" } ? "needs you" : "elsewhere"
            if got == w.expected {
                print("ok    \(w.name)")
            } else {
                failed += 1
                print("FAIL  \(w.name): \(got), should be \(w.expected)")
            }
        }
        // Snooze times: Monday morning is offered unless it's tomorrow.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func at3pm(_ text: String) -> Date { ISO8601DateFormatter().date(from: text + "T15:00:00Z")! }
        let choices: [(name: String, now: Date, expected: [String])] = [
            ("On a Wednesday, Monday morning is five days on", at3pm("2026-12-16"),
             ["2026-12-17 08:00", "2026-12-21 08:00"]),
            ("On a Monday, Monday morning is next week's", at3pm("2026-12-14"),
             ["2026-12-15 08:00", "2026-12-21 08:00"]),
            ("On a Sunday, tomorrow morning is Monday morning: offered once", at3pm("2026-12-20"),
             ["2026-12-21 08:00"]),
        ]
        let printed = DateFormatter()
        printed.dateFormat = "yyyy-MM-dd HH:mm"
        printed.timeZone = calendar.timeZone
        printed.locale = Locale(identifier: "en_US_POSIX")
        for c in choices {
            let got = snoozeChoices(now: c.now, calendar: calendar).dropFirst(2).map { printed.string(from: $0.until) }
            if got == c.expected {
                print("ok    \(c.name)")
            } else {
                failed += 1
                print("FAIL  \(c.name): \(got), should be \(c.expected)")
            }
        }
        // Typed snooze times, read on a Wednesday at 15:00.
        let wednesday = at3pm("2026-12-16")
        let typed: [(text: String, expected: String?)] = [
            ("monday 8am", "2026-12-21 08:00"),
            ("Monday 9 am", "2026-12-21 09:00"),
            ("monday", "2026-12-21 08:00"),
            ("mon 9", "2026-12-21 09:00"),
            ("monday 3", "2026-12-21 15:00"),
            ("sat", "2026-12-19 08:00"),
            ("saturday morning", "2026-12-19 08:00"),
            ("wednesday", "2026-12-23 08:00"),
            ("9", "2026-12-16 21:00"),
            ("9am", "2026-12-17 09:00"),
            ("4pm", "2026-12-16 16:00"),
            ("14:30", "2026-12-17 14:30"),
            ("today 8", "2026-12-16 20:00"),
            ("tomorrow", "2026-12-17 08:00"),
            ("tomorrow 14:30", "2026-12-17 14:30"),
            ("tomorrow 9h30", "2026-12-17 09:30"),
            ("friday evening", "2026-12-18 18:00"),
            ("tonight", "2026-12-16 20:00"),
            ("in 2 hours", "2026-12-16 17:00"),
            ("in 30 min", "2026-12-16 15:30"),
            ("in 3 days", "2026-12-19 15:00"),
            ("", nil),
            ("whenever", nil),
            ("monday 25:00", nil),
            ("13pm", nil),
        ]
        for t in typed {
            let got = parseSnoozeTime(t.text, now: wednesday, calendar: calendar).map { printed.string(from: $0) }
            if got == t.expected {
                print("ok    Typed \(t.text.debugDescription) reads as \(t.expected ?? "nothing")")
            } else {
                failed += 1
                print("FAIL  Typed \(t.text.debugDescription) reads as \(got ?? "nothing"), should be \(t.expected ?? "nothing")")
            }
        }
        // A date only Apple's date reading understands, in the Mac's own time
        // zone: a day without a time is in the morning.
        var local = Calendar.current
        local.timeZone = .current
        let detected = parseSnoozeTime("dec 28", now: wednesday).map { local.dateComponents([.month, .day, .hour], from: $0) }
        let detectedOk = detected?.month == 12 && detected?.day == 28 && detected?.hour == morningHour
        print(detectedOk ? "ok    Typed \"dec 28\" reads as 28 Dec in the morning"
              : "FAIL  Typed \"dec 28\" reads as \(String(describing: detected)), should be 28 Dec at \(morningHour):00")
        if !detectedOk { failed += 1 }
        // The reply Haiku reads stops at your last message, so a question
        // you already answered isn't read as asked again.
        let replies: [(name: String, build: (FakeLog) -> Void, expected: String)] = [
            ("Reply after your answer sent with an app note leaves out the question you answered",
             { l in
                 l.you("Is PR 101 ready?")
                 l.reply("All that's left is your approval. Approve PR 101 for merging?")
                 l.youWithNote("Yes, merge it")
                 l.toolCall()
                 l.toolResult("ok")
                 l.reply("The tests are running. I'll merge once they pass.")
             },
             "The tests are running. I'll merge once they pass."),
        ]
        for (i, r) in replies.enumerated() {
            let log = FakeLog("reply\(i)")
            r.build(log)
            log.write()
            let got = TranscriptReader.parse(path: log.path, cliSessionId: log.id).0.reply?.text ?? ""
            if got == r.expected {
                print("ok    \(r.name)")
            } else {
                failed += 1
                print("FAIL  \(r.name): \(got.debugDescription), should be \(r.expected.debugDescription)")
            }
        }
        // "Allow / Deny" prompts read from the desktop app's log: one the
        // app cancels is no longer open.
        let promptLogs: [(name: String, log: String, expected: [String])] = [
            ("A prompt the app cancelled is closed",
             """
             2026-01-02 10:00:00 [info] Emitted tool permission request aaaa-1111 for computer:request_access in session local_0000-aaaa
             2026-01-02 10:03:00 [info] Permission request aaaa-1111 for computer:request_access aborted
             """, []),
            ("A prompt nobody answered stays open",
             """
             2026-01-02 10:00:00 [info] Emitted tool permission request bbbb-2222 for Bash in session local_0000-bbbb
             """, ["bbbb-2222"]),
            ("A prompt you answered is closed",
             """
             2026-01-02 10:00:00 [info] Emitted tool permission request cccc-3333 for Bash in session local_0000-cccc
             2026-01-02 10:01:00 [info] Received permission response for cccc-3333: deny (tool: Bash)
             """, []),
            ("A prompt the app denied on a scheduled run is closed",
             """
             2026-01-02 10:00:00 [info] Emitted tool permission request dddd-4444 for Bash in session local_0000-dddd
             2026-01-02 10:49:00 [warn] [CCD] Session local_0000-dddd: denied 1 permission prompt(s) unanswered for 2925s on a scheduled-task run (process untouched)
             """, []),
            ("A prompt logged as the turn ended stays open until another turn ends",
             """
             2026-01-02 10:00:00 [info] [Stop hook] Query completed for session local_0000-eeee
             2026-01-02 10:00:00 [info] Emitted tool permission request eeee-5555 for Bash in session local_0000-eeee
             """, ["eeee-5555"]),
            ("A prompt is closed once its session finishes another turn",
             """
             2026-01-02 10:00:00 [info] [Stop hook] Query completed for session local_0000-ffff
             2026-01-02 10:00:00 [info] Emitted tool permission request ffff-6666 for Bash in session local_0000-ffff
             2026-01-02 14:00:00 [info] [Stop hook] Query completed for session local_0000-ffff
             """, []),
        ]
        for p in promptLogs {
            let got = openPrompts([:], after: p.log).keys.sorted()
            if got == p.expected {
                print("ok    \(p.name)")
            } else {
                failed += 1
                print("FAIL  \(p.name): \(got), should be \(p.expected)")
            }
        }
        let total = cases.count + rows.count + fresh.count + merges.count + snoozes.count + waits.count + choices.count
            + typed.count + 1 + projects.count + prCases.count + replies.count + promptLogs.count
        print("\(total - failed) of \(total) passed")
        try? FileManager.default.removeItem(atPath: scratch)
        exit(failed == 0 ? 0 : 1)
    }
}

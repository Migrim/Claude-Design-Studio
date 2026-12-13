import Foundation

/// One design's running request: everything the chat, the canvas and the live panels show while Claude works.
/// Each design has its own, so several designs can be worked on at the same time (like separate Claude Code
/// sessions); the views read the one of the design on screen through AppModel.
@MainActor
@Observable
final class LiveRun {
    let pid: String
    init(pid: String) { self.pid = pid }

    var optimizing = false   // an optimize run: the preview stays closed meanwhile
    var phase: AppModel.Phase = .starting
    var startedAt = Date()
    var writingStartedAt: Date?
    /// The page as Claude is writing it (local files inlined), shown on the canvas.
    var livePreview: String?
    var streamText = ""
    var thinkingText = ""
    /// Claude's text since its last tool call: what becomes the reply.
    var replyText = ""
    /// What Claude did so far in this run (files read, searches).
    var activityLog: [String] = []
    /// What Claude is doing in its working folder right now (e.g. "Writing index.html"); nil while it thinks or replies.
    var agentAction: String?
    /// The file being written, as far as it has streamed (Output tab).
    var liveCode = ""
    /// Characters of code Claude has written in this run (Writes and Edits).
    var codeChars = 0
    /// Files Claude changed in this run, and how many Edits it made.
    var filesTouched: [String] = []
    var editCount = 0
    /// The run's transcript so far (thinking, notes, tool calls with results and diffs) and to-do list.
    var liveTranscript = Transcript()
    var liveInputTokens = 0
    var liveOutputTokens = 0
    /// Status card: what the codebase import is doing right now.
    var codebaseNote: String?
    /// Messages sent into the run that Claude hasn't picked up yet, and one to run when it finishes.
    var steerPending: [AppModel.SteerMessage] = []
    var queuedPrompt: String?
    /// Variations being built in parallel (empty for a normal request).
    var variationJobs: [AppModel.VariationJob] = []
    /// The design system the run was started with.
    var systemID: String?
    /// Questions, plans and network requests waiting for the user, oldest first.
    var prompts: [PermissionRequest] = []
    /// Comments this run is applying (animated in the Comments list).
    var workingComments: Set<String> = []
    /// The page Claude last wrote, so the live preview can follow changes to stylesheets and scripts.
    var lastPage: String?

    @ObservationIgnored var runner: ClaudeRunner?
    @ObservationIgnored var variationRunners: [ClaudeRunner] = []
    @ObservationIgnored var task: Task<Void, Never>?
    @ObservationIgnored var lastPreview = Date.distantPast
}

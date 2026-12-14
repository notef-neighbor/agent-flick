import Foundation

let job = BoardLine.job(from: "job a1 ADVPILOT 1; OPEN Settings; TAP Battery; END")
expectEqual(job, BoardJob(id: "a1", planText: "ADVPILOT 1; OPEN Settings; TAP Battery; END"))
expect((try? PlanText.parse(job?.planText ?? "")) != nil, "the announced plan parses as written")
expectEqual(BoardLine.job(from: "job  x_7-b   ADVPILOT 1; HOME; END")?.id, "x_7-b", "extra spaces between the parts")

// Replies to the app's own commands and anything else on the link are not instructions.
expect(BoardLine.job(from: "42 ok") == nil)
expect(BoardLine.job(from: "42 err busy") == nil)
expect(BoardLine.job(from: "job") == nil)
expect(BoardLine.job(from: "job a1") == nil, "an id without a plan")
expect(BoardLine.job(from: "jobs a1 ADVPILOT 1; END") == nil)
expect(BoardLine.job(from: "JOB a1 ADVPILOT 1; END") == nil, "the keyword is lower case on the wire")
expect(BoardLine.job(from: "job a/1 ADVPILOT 1; END") == nil, "ids are letters, digits, - and _")
expect(BoardLine.job(from: "job 12345678901234567 ADVPILOT 1; END") == nil, "ids are at most 16 characters")
expect(BoardLine.job(from: "job ａ１ ADVPILOT 1; END") == nil, "ids are ASCII")

if let job {
    expectEqual(BoardLine.done(job, .verified), "jobdone a1 verified")
    expectEqual(BoardLine.done(job, .notVerified), "jobdone a1 not_verified")
    expectEqual(BoardLine.done(job, .blocked), "jobdone a1 blocked")
}

// The board may take an instruction back.
expectEqual(BoardLine.message(from: "jobcancel a1"), .cancel(id: "a1"))
expectEqual(BoardLine.message(from: "job a1 ADVPILOT 1; HOME; END"), .job(BoardJob(id: "a1", planText: "ADVPILOT 1; HOME; END")))
expect(BoardLine.message(from: "jobcancel") == nil, "a cancel without an id")
expect(BoardLine.message(from: "jobcancel a1 now") == nil, "a cancel takes nothing but the id")
expect(BoardLine.message(from: "jobcancel a/1") == nil, "the id of a cancel is held to the same rule")
expect(BoardLine.message(from: "jobdone a1 verified") == nil, "the app's own answer is not something the board says")
expect(BoardLine.job(from: "jobcancel a1") == nil, "a cancel is not an instruction")

// A board that hears no answer says its line again; that must never become a second run.
let first = BoardJob(id: "a1", planText: "ADVPILOT 1; HOME; END"), second = BoardJob(id: "b2", planText: "ADVPILOT 1; BACK; END")
let repeated = BoardJob(id: "a1", planText: "ADVPILOT 1; OPEN Settings; END")
var queue = BoardQueue()
expectEqual(queue.receipt(for: first), .new)
expectEqual(queue.start(), nil, "nothing to start in an empty queue")
queue.add(first)
expectEqual(queue.receipt(for: first), .known, "waiting")
expectEqual(queue.receipt(for: repeated), .known, "the id decides, not the plan that came with it")
queue.add(repeated)
queue.add(second)
expectEqual(queue.waiting, [first, second], "a repeated id is not queued twice; the first plan stays")
expectEqual(queue.start(), first, "first come, first carried out")
expectEqual(queue.atWork, first)
expectEqual(queue.start(), nil, "one at a time")
expectEqual(queue.receipt(for: first), .known, "at work")
expectEqual(queue.withdraw("a1"), nil, "what is at work cannot be withdrawn")
queue.answered(first, .verified)
expectEqual(queue.atWork, nil)
expectEqual(queue.receipt(for: first), .answered(.verified), "answered: the board gets the same answer again")
queue.add(first)
expectEqual(queue.waiting, [second], "an answered id does not run again")
expectEqual(queue.withdraw("b2"), second, "a waiting instruction can be taken back")
expectEqual(queue.withdraw("b2"), nil, "once")
expectEqual(queue.withdraw("zz"), nil, "an id never heard of")
expectEqual(queue.receipt(for: second), .new, "a withdrawn instruction leaves no trace until it is answered")

// An instruction refused while the app was not waiting is answered too, and stays answered.
queue.answered(second, .blocked)
expectEqual(queue.receipt(for: second), .answered(.blocked))
queue.add(BoardJob(id: "c3", planText: "ADVPILOT 1; HOME; END"))
queue.add(BoardJob(id: "d4", planText: "ADVPILOT 1; HOME; END"))
expectEqual(queue.drain().map(\.id), ["c3", "d4"], "what was never started is handed back")
expectEqual(queue.waiting, [], "and is gone")
expectEqual(queue.start(), nil)

// Only the latest answers are kept.
for number in 0..<BoardQueue.answersKept {
    queue.answered(BoardJob(id: "n\(number)", planText: ""), .notVerified)
}
expectEqual(queue.receipt(for: first), .new, "an answer older than the last \(BoardQueue.answersKept) is forgotten")
expectEqual(queue.receipt(for: BoardJob(id: "n0", planText: "")), .answered(.notVerified), "the oldest one kept")
finish("BoardJob")

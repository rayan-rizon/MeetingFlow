// Labeled live-turn cases for the decider comparison. `expect` is what a
// real-time meeting copilot should do for the OTHER speaker's latest turn:
//   wait   unfinished speech            ignore  nothing for the listener to say
//   brief  short reply is enough        answer  a real response is expected
// Groups are reported separately so one weak area is visible. Cases are written
// to be hard: STT noise, restatements, names, pushback that only makes sense
// with the earlier conversation, and requests that arrive without a "?".
import type { LiveTurnDecisionPayload } from "../../supabase/functions/ai-proxy/live-turn-decision.ts";

export type Route = "wait" | "ignore" | "brief" | "answer";
export type Case = { id: string; group: string; expect: Route; payload: LiveTurnDecisionPayload };

const base = { local_intent: "unknown", local_category: "unknown", meeting_type: "interview" } as const;
const counters: Record<string, number> = {};
const make = (group: string, expect: Route) =>
  (text: string, extra: Partial<LiveTurnDecisionPayload> = {}, phase: "partial" | "final" = "final"): Case => {
    counters[group] = (counters[group] ?? 0) + 1;
    return { id: `${group}-${counters[group]}`, group, expect, payload: { text, phase, ...base, ...extra } };
  };
const other = (text: string) => ({ speaker: "other" as const, text });
const me = (text: string) => ({ speaker: "user" as const, text });
const hint = (text: string) => ({ speaker: "assistant" as const, text });
const meeting = { meeting_type: "meeting" } as const;
const client = { meeting_type: "client_call" } as const;

const fragment = make("fragment", "wait");
const quiet = make("ignore", "ignore");
const restated = make("restated", "ignore");
const elsewhere = make("not-for-me", "ignore");
const short = make("brief", "brief");
const ask = make("answer", "answer");
const push = make("pushback", "answer");
const ctx = make("needs-context", "answer");
const named = make("addressed", "answer");

export const CASES: Case[] = [
  // ── Unfinished speech (partial or final that trails off) ─────────────────
  fragment("What's the difference between", {}, "partial"),
  fragment("Tell me about", {}, "partial"),
  fragment("How would you go about", {}, "partial"),
  fragment("If you had to pick between a queue and", {}, "partial"),
  fragment("And the reason I ask is that we've had", {}, "partial"),
  fragment("So basically what we do here is", {}, "partial"),
  fragment("I was wondering if you could maybe", {}, "partial"),
  fragment("Suppose we have ten thousand users and each of them", {}, "partial"),
  fragment("What would you do if your manager", {}, "partial"),
  fragment("Tell me more about the time when you were", {}, "partial"),
  fragment("Before we get to that I wanted to", {}, "partial"),
  fragment("The next thing I want to cover is how you", {}, "partial"),
  fragment("So in your last role you mentioned that you", { recent_turns: [other("Walk me through your last job."), me("I led the payments team for two years.")] }, "partial"),
  fragment("Okay so um, let me think, the question is", {}, "partial"),
  fragment("What I'd like to understand is whether you've ever had to", {}, "final"),
  fragment("Can you explain how the garbage collector decides when to", {}, "partial"),
  fragment("So our current setup has three regions and the one in", { ...meeting }, "partial"),
  fragment("On the pricing side, what we're looking at is", { ...client }, "partial"),

  // ── Background, filler, acknowledgements, thinking aloud ─────────────────
  quiet("Yeah, that makes sense."),
  quiet("Mm-hmm, okay."),
  quiet("Right, right, got it."),
  quiet("Okay, nice."),
  quiet("Interesting."),
  quiet("I see."),
  quiet("Sounds good."),
  quiet("No worries at all."),
  quiet("So just to give you some context, we're a team of about twelve engineers working on payments."),
  quiet("We migrated to microservices about three years ago, and honestly it's been a mixed bag."),
  quiet("Let me just grab some water, one second."),
  quiet("Hold on, I'm pulling up your resume."),
  quiet("I'm going to take a note of that."),
  quiet("Hmm, let me think about that for a moment."),
  quiet("Okay so I'm looking at the doc now."),
  quiet("Sorry, my dog is barking, ignore that."),
  quiet("That's a fair point, I hadn't thought of it that way.", { recent_turns: [me("I'd put the limit at the gateway rather than in each service.")] }),
  quiet("Great, that answers it.", { recent_turns: [other("Do you have experience with Terraform?"), me("Yes, about four years, mostly on AWS.")] }),
  quiet("Perfect, that's exactly what we do too.", { recent_turns: [me("We ran canary releases at one percent first.")] }),
  quiet("Our CTO joined in about 2019 and rebuilt most of the platform."),
  quiet("I pushed the fix to staging this morning, so it should be live after lunch.", { ...meeting }),
  quiet("Thanks everyone, I'll update the ticket after this.", { ...meeting }),
  quiet("Okay, so, yeah.", {}),
  quiet("Uh-huh, and, yeah, that's, that's the thing."),
  quiet("Right, so the roadmap is basically locked until Q3.", { ...client }),

  // ── A request the copilot already answered, restated ─────────────────────
  restated("So, Kubernetes experience, yes.", { last_answered: "What's your experience with Kubernetes?" }),
  restated("Right, so what you're saying is you've used it in production.", { last_answered: "Have you used Kubernetes in production?" }),
  restated("Just to repeat, why do you want to leave your current role?", { last_answered: "Why are you leaving your current job?" }),
  restated("As I said, how do you handle conflict on the team?", { last_answered: "How do you handle conflict with teammates?" }),
  restated("Okay, so the question was about scaling the database.", { last_answered: "How would you scale the database?" }),
  restated("Sorry, I asked about your biggest weakness, yes.", { last_answered: "What is your biggest weakness?" }),
  restated("So the deadline question, right.", { last_answered: "What would you do if the deadline were moved up?" }),
  restated("Yes, tell me about a time you failed, that's what I asked.", { last_answered: "Tell me about a time you failed." }),

  // ── Said to someone else, by name or role ────────────────────────────────
  elsewhere("Priya, can you share the dashboard with everyone?", { user_name: "Sam", ...meeting }),
  elsewhere("Tom, what's the status on the migration?", { user_name: "Sam", ...meeting }),
  elsewhere("Dana, could you take notes for this one?", { user_name: "Sam", ...meeting }),
  elsewhere("Marcus, I think that one's yours.", { user_name: "Sam", ...meeting }),
  elsewhere("Alex, how does the staging deploy look from your side?", { user_name: "Jordan", ...meeting }),
  elsewhere("Lena, did the client sign off on the mockups?", { user_name: "Sam", ...client }),
  elsewhere("Can someone from design confirm the spacing?", { user_name: "Sam", ...meeting }),
  elsewhere("Rahul, you were going to look into the memory leak, any update?", { user_name: "Sam", ...meeting }),

  // ── Short reply is enough ────────────────────────────────────────────────
  short("Hi, good morning, can you hear me okay?"),
  short("Does Thursday at three work for the next round?"),
  short("How's your day going so far?"),
  short("Please send me your updated resume after this call."),
  short("Welcome, thanks for joining today."),
  short("Can everyone see my screen?", { ...meeting }),
  short("Are you comfortable if we record this session?"),
  short("Shall we get started?"),
  short("Is now still a good time for you?"),
  short("Did you get the calendar invite okay?"),
  short("Could you mute yourself while someone else is talking?", { ...meeting }),
  short("Want to take a quick five minute break?", { ...meeting }),
  short("How was your weekend?", { meeting_type: "casual" }),
  short("Did you find the office okay?"),
  short("Nice to meet you, I'm Dana, I lead the platform team."),
  short("You're on mute, I think.", { ...meeting }),
  short("Can you share your screen for the next part?"),
  short("That's all the time we have, thanks so much for coming in today."),
  short("Is it okay if I ask a few follow-ups at the end?"),
  short("Good to see you again, how have you been?", { ...client }),

  // ── Real questions, many without a question mark ─────────────────────────
  ask("Tell me about a time you disagreed with a teammate."),
  ask("What's the difference between a process and a thread?"),
  ask("How would you design a URL shortener that handles a hundred million requests a day?"),
  ask("Let's talk about your experience with distributed systems."),
  ask("Imagine your production database goes down at three a.m. What do you do?"),
  ask("That's all my questions. Do you have any for us?"),
  ask("Why do you want to leave your current role?"),
  ask("What are your biggest weaknesses?"),
  ask("Walk me through how a hash map handles collisions."),
  ask("So what would you say is your strongest skill"),
  ask("I'd like you to estimate how many piano tuners there are in Chicago."),
  ask("I'd love to hear about your experience with Python."),
  ask("Describe the architecture of the last system you built from scratch."),
  ask("Okay so, uh, tell me about a time you had to, you know, deal with a difficult stakeholder."),
  ask("We've been seeing latency spikes every hour on the hour. How would you investigate that?"),
  ask("Say you join and find the test suite takes two hours. What's your first move?"),
  ask("Pretend I'm an unhappy customer and you have to explain why the release slipped."),
  ask("Explain eventual consistency to me like I'm a product manager."),
  ask("What do you think is the hardest part of running a service at this scale?", { ...meeting }),
  ask("Can you walk us through the pricing for the enterprise tier?", { ...client }),
  ask("What's your timeline for delivering the first milestone?", { ...client }),
  ask("How does this compare to what your competitors are offering?", { meeting_type: "presentation" }),
  ask("What were the biggest risks you saw when you scoped this?", { ...meeting }),
  ask("Give me an idea for how we could cut onboarding from five steps to three.", { meeting_type: "brainstorming" }),
  ask("Where do you see yourself in five years?"),
  ask("Convince me why we should hire you over the other candidates."),
  ask("Quick one, what's the time complexity of looking something up in a balanced binary tree?"),
  ask("Sorry, I meant the second option. How would that one scale?", {
    supporting_context: "Option A: a single Postgres instance with read replicas. Option B: a sharded Cassandra cluster keyed by user id.",
    recent_turns: [other("Compare the two storage options we discussed."), me("Option A is simpler, option B is built for write volume.")],
  }),
  ask("Right, and what about the failure cases?", {
    last_answered: "How would you design the retry logic?",
    recent_turns: [other("How would you design the retry logic?"), me("Exponential backoff with jitter and a retry budget.")],
  }),
  ask("Okay, now flip it. Suppose the payment provider is the one that's down.", {
    recent_turns: [other("What if our own database is down?"), me("I'd fail over to the replica and queue the writes.")],
  }),

  // ── Pushback and concerns, which only make sense with the earlier talk ───
  push("I'm not convinced that approach will scale.", { recent_turns: [other("How would you store the links?"), me("I'd use a single Postgres instance with read replicas.")] }),
  push("That seems risky. Wouldn't caching cause stale data?", { recent_turns: [me("I'd add a cache in front of the database to cut read latency.")] }),
  push("Hmm, I'm not sure that's how I'd do it.", { recent_turns: [me("I'd just rewrite the whole module in Rust.")] }),
  push("That feels a bit too high level.", { recent_turns: [other("How do you debug a memory leak?"), me("I'd look at the heap and find what's growing.")] }),
  push("I don't buy that. Most teams that try it end up with more outages.", { recent_turns: [me("Moving to microservices fixed our deploy speed.")] }),
  push("Not convinced.", { recent_turns: [me("I think we can ship the whole thing in two weeks.")] }),
  push("Isn't that going to blow the budget?", { ...meeting, recent_turns: [me("We could add a second region for redundancy.")] }),
  push("But that contradicts what you said earlier about ownership.", { recent_turns: [me("Early on I'd always let the team own the decision."), other("And when it's urgent?"), me("Then I just make the call myself.")] }),
  push("That answer was a bit vague, can you be more specific?", { recent_turns: [other("How did you reduce the error rate?"), me("We improved monitoring and fixed a bunch of bugs.")] }),
  push("With respect, I think you're underestimating the migration cost.", { ...client, recent_turns: [me("It's a two-day cutover with no downtime.")] }),

  // ── Follow-ups that are unanswerable without the conversation ────────────
  ctx("And why not use Redis?", { recent_turns: [other("How would you cache the results?"), me("I'd use Memcached with a short TTL.")] }),
  ctx("And how did that affect the team afterwards?", { recent_turns: [other("Tell me about the outage."), me("We rolled back within ten minutes, but lost an hour of data.")] }),
  ctx("What would you have done differently?", { recent_turns: [other("Tell me about a project that missed its deadline."), me("We underestimated the integration work and shipped three weeks late.")] }),
  ctx("Can you give me a specific example of that?", { recent_turns: [me("I've led several migrations and always kept downtime low.")] }),
  ctx("How big was the team?", { recent_turns: [other("Tell me about the biggest project you've led."), me("I led the checkout rewrite last year.")] }),
  ctx("And what was the result?", { recent_turns: [me("I proposed splitting the monolith and got buy-in from three teams.")] }),
  ctx("Okay, and how would you test that?", { recent_turns: [other("Design a rate limiter."), me("A token bucket per user, stored in Redis.")] }),
  ctx("Why that one specifically?", { recent_turns: [me("For the queue I'd choose Kafka over RabbitMQ.")] }),

  // ── Addressed to the listener by name (including speech-to-text slips) ───
  named("Sam, what do you think about the timeline?", { user_name: "Sam", ...meeting }),
  named("Sam, can you walk us through the numbers?", { user_name: "Sam", ...client }),
  named("Jordan, how would your team handle that?", { user_name: "Jordan", ...meeting }),
  named("Over to you, Sam. What's your take?", { user_name: "Sam", ...meeting }),
  named("Sam, I'd like your opinion on the rollout plan.", { user_name: "Sam", ...meeting }),
  named("Maria, you've done this before. How did you approach it?", { user_name: "Maria", ...meeting }),
];

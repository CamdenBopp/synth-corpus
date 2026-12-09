"""sentences.py <count> <out metadata.csv>
Original sentences for the intonation teacher, in kinds LJSpeech rarely has:
yes/no, wh-, alternative and declarative questions, commands, lists, times
and numbers, short replies, conditionals and exclamations. Seeded, so the
same count always gives the same file. Written as id|text|text."""
import random, sys

R = random.Random(20261207)
pick = R.choice

people = ["you", "we", "they", "your sister", "the driver", "my neighbor", "the teacher", "your brother", "the doctor", "our team"]
things = ["the report", "the keys", "the tickets", "the recipe", "the package", "the map", "the letter", "the charger", "the umbrella", "the receipt",
          "the blue jacket", "the new phone", "the garden hose", "the spare tire", "the meeting notes", "the photo album", "the bus schedule"]
places = ["the kitchen", "the office", "the station", "the library", "the garage", "the park", "the airport", "the hospital", "the market", "the hotel",
          "the north entrance", "the second floor", "the parking lot", "the back yard", "the corner store"]
times = ["tonight", "tomorrow", "this morning", "on Friday", "next week", "after lunch", "before dinner", "at noon", "this weekend", "on Monday"]
verbs = [("find", "found"), ("bring", "brought"), ("send", "sent"), ("check", "checked"), ("read", "read"), ("open", "opened"), ("fix", "fixed"),
         ("move", "moved"), ("call", "called"), ("print", "printed"), ("clean", "cleaned"), ("pack", "packed")]
foods = ["eggs", "milk", "bread", "butter", "apples", "rice", "coffee", "tea", "cheese", "onions", "carrots", "lemons", "pasta", "soup"]
numbers = ["two", "three", "four", "five", "seven", "nine", "ten", "twelve", "fifteen", "twenty", "thirty", "forty five", "sixty", "a hundred"]
hours = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
minutes = ["", " fifteen", " thirty", " forty five", " o'clock", " twenty"]
days = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
adjectives = ["ready", "open", "closed", "late", "early", "finished", "broken", "available", "busy", "quiet", "warm", "cold"]

def cap(s): return s[0].upper() + s[1:]
def be(p): return "are" if p in ("you", "we", "they") else "is"
def do(p): return "do" if p in ("you", "we", "they") else "does"

def yes_no():
    p, (v, _), t = pick(people), pick(verbs), pick(things)
    return pick([
        f"{cap(do(p))} {p} want to {v} {t} {pick(times)}?",
        f"Can {p} {v} {t}?",
        f"Could {p} {v} {t} for me?",
        f"Did {p} {v} {t} {pick(times)}?",
        f"{cap(be(p))} {p} still at {pick(places)}?",
        f"Is {t} in {pick(places)}?",
        f"Will {p} be {pick(adjectives)} {pick(times)}?",
        f"Should we {v} {t} now?",
        f"Have you seen {t}?",
        f"Was {pick(places)} {pick(adjectives)} {pick(times)}?",
        f"Would you like some {pick(foods)}?",
        f"Is it {pick(adjectives)}?",
    ])

def wh():
    p, (v, _), t = pick(people), pick(verbs), pick(things)
    return pick([
        f"Where did {p} put {t}?",
        f"What time {do(p)} {p} leave {pick(times)}?",
        f"When {do(p)} {pick(places)} open?",
        f"Why {be(p)} {p} so {pick(adjectives)}?",
        f"How many {pick(foods)} do we need?",
        f"Which {pick(['door', 'bus', 'room', 'file', 'road'])} goes to {pick(places)}?",
        f"Who will {v} {t}?",
        f"What happened to {t}?",
        f"How long does it take to get to {pick(places)}?",
    ])

def alternative():
    a, b = R.sample(foods, 2)
    return pick([f"Do you want {a} or {b}?", f"Should we meet {pick(times)} or {pick(times)}?",
                 f"Is it in {pick(places)} or {pick(places)}?"])

def declarative_question():
    p = pick(people)
    return pick([f"{cap(p)} {be(p)} coming {pick(times)}?", f"{cap(pick(things))} is {pick(adjectives)}?", f"You already {pick(verbs)[1]} {pick(things)}?"])

def command():
    (v, _), t = pick(verbs), pick(things)
    return pick([f"{cap(v)} {t} before you leave.", f"Please {v} {t}.", f"Turn {pick(['on', 'off'])} the lights in {pick(places)}.",
                 f"Take {t} to {pick(places)}.", f"Don't forget to {v} {t} {pick(times)}.", f"Wait for me at {pick(places)}."])

def listing():
    items = R.sample(foods, R.randint(3, 5))
    return pick([f"We need {', '.join(items[:-1])}, and {items[-1]}.", f"I bought {', '.join(items[:-1])}, and {items[-1]}.",
                 f"Don't forget the {', '.join(items[:-1])}, and {items[-1]}."])

def numeric():
    return pick([f"Your appointment is at {pick(hours)}{pick(minutes)} on {pick(days)}.", f"The total comes to {pick(numbers)} dollars.",
                 f"There are {pick(numbers)} people waiting.", f"The train leaves at {pick(hours)}{pick(minutes)}.",
                 f"It's {pick(numbers)} degrees outside.", f"The battery is at {pick(numbers)} percent."])

def reply():
    return pick(["Yes.", "No.", "Sure.", "Okay.", "Thank you.", "No, thank you.", "Yes, please.", "Sure, that works.", "Maybe later.",
                 "I don't think so.", "Of course.", "Not yet.", "Good morning.", "Good night.", "See you soon."])

def conditional():
    p, (v, _), t = pick(people), pick(verbs), pick(things)
    return pick([f"If it rains {pick(times)}, we'll stay inside.", f"When {p} {pick(['gets', 'get'])} to {pick(places)}, {v} {t}.",
                 f"After you {v} {t}, call me.", f"Before we leave, let's {v} {t}.", f"{cap(p)} {pick(verbs)[1]} {t}, but it was {pick(adjectives)}."])

def exclamation():
    return pick(["That's wonderful!", "What a great idea!", "Watch out!", "I can't believe it!", f"{cap(pick(places))} is so {pick(adjectives)}!",
                 "Congratulations!", "That was close!"])

kinds = [(yes_no, 5), (wh, 4), (alternative, 1), (declarative_question, 1), (command, 3), (listing, 2), (numeric, 2), (reply, 1),
         (conditional, 3), (exclamation, 1)]
pool = [k for k, w in kinds for _ in range(w)]
count, out = int(sys.argv[1]), sys.argv[2]
seen, lines = set(), []
while len(lines) < count:
    s = pick(pool)()
    if s in seen: continue
    seen.add(s)
    lines.append(f"T{len(lines):05d}|{s}|{s}")
open(out, "w").write("\n".join(lines) + "\n")
print(len(lines), "sentences")

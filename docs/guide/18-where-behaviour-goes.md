# 18. But what do I do with all these service objects?

> "Building an object-oriented application means inventing appropriate machinery. We
> represent real-world information, processes, interactions, relationships, even errors,
> by inventing objects that don't exist in the real world. We give life and intelligence
> to inanimate things. We take difficult-to-comprehend real-world objects and split them
> into simpler, more manageable software ones. We invent new objects. Each has a specific
> role to play in the application. Our measure of success lies in how clearly we invent a
> software reality that satisfies our application's requirements---and not in how closely
> it resembles the real world."
> — Rebecca Wirfs-Brock

Seventeen chapters in, it would be easy to conclude that everything is a journey now.
It isn't. Every concept in an application is an object, and a journey is one kind of
object: the kind you invent for a *process*, meaning work that touches the world, in
steps, where a crash or a retry halfway through has to mean something. Most of an
application's concepts are not processes. They are values, calculations and small
policies, and those want other kinds of object.

The trouble is the space in between. When you have some behaviour and no obvious home for
it, the reflex in Ruby is a service object: a class named for a verb, an `initialize`
that stores the arguments, and a `call`. It always compiles and it never argues. It is
also, nearly always, a sign that you stopped inventing too early. Wirfs-Brock's measure
is how clearly you invent the software reality. A service object names the *activity*
and skips the invention. The thing the activity produces, or the process it belongs to,
is still waiting to be named.

This chapter is a short course in finding it. The examples come from a real codebase
built on this framework, retold in a simpler domain wherever the original needs too much
setup. Each shows the smell,
the question to ask, the reshape, and why the reshape is better. They escalate, from a
value that should build itself to a procedure that should be a journey. Then come the
cases where a plain function, or a `.call`, is exactly right. The rules come last, in one
place, once the examples have earned them. The decisions behind them are recorded in
[Concepts are objects; a journey is the object for a process](../adr/0042-a-journey-is-the-object-for-a-process.md).

## What a service object is

Here is the shape, in the one line that gives it away:

```ruby
FeedbackStats.new(window:).call
```

An object is built and sent one message in the same expression, and then thrown away.
Nothing else ever talks to it. Its cousin is the class-level version, `def self.call`.
Either way, it is a function or a procedure wearing a class.

`.call` itself is not the problem. It is the protocol Ruby gives any callable, and a
pluggable algorithm or policy should answer it. The problem is the class that holds no
concept, so that building it and calling it are one act.

So the question for every service object is: *what is this really?* There are four
answers, and they are the rest of the chapter.

- It answers a value, and the value is the concept.
- It is a function, and belongs beside its data or on a module named for its domain.
- It is a pluggable policy, and `.call` is right.
- It is a procedure with steps. That is a process concept, and the object for a process is
  a journey.

## A value that constructs itself

Say an app shows readers things, lets them vote each one up or down, and has an admin
page that reports the votes over a time window: how many, how many up, what share were
up. The figures are computed like this:

```ruby
class FeedbackStats
  Result = Data.define(:total_feedback, :upvotes, :upvote_rate)

  def initialize(window:)
    @window = window
  end

  def call
    feedback = Feedback.where(created_at: @window)
    total    = feedback.count
    upvotes  = feedback.where(vote: "up").count
    Result.new(total_feedback: total, upvotes:, upvote_rate: percent(upvotes, total))
  end
  # …
end

feedback = FeedbackStats.new(window:).call
```

**The question.** What does `call` answer? A `FeedbackStats::Result`. So the thing named
`FeedbackStats` isn't the feedback stats. It is a machine for making them, and the stats
themselves are a nested afterthought called `Result`.

**The reshape.** Let the stats be the class, and let the class build itself:

```ruby
class FeedbackStats < Data.define(:total_feedback, :upvotes, :upvote_rate)
  def self.over(window)
    feedback = Feedback.where(created_at: window)
    total    = feedback.count
    upvotes  = feedback.where(vote: "up").count
    new(total_feedback: total, upvotes:, upvote_rate: percent(upvotes, total))
  end
  # …
end

feedback = FeedbackStats.over(window)
```

**Why.** There is now one class where there were two, and its name is true. The
constructor reads as English: the feedback stats over a window. Value classes are open
to class methods for exactly this reason. Writing a separate builder for a value is
making Ruby imitate a language where a function has to exist to construct one.

One caution about naming. `.of`, `.for`, `.to`, `.over` and `.collect` are constructor
names. A class method wearing one of them returns an instance. If it returns a String,
a Hash or a count, it is a function in a constructor's clothes, which is the next
example's trap.

## A concept hiding behind a method name

Say the same app handles listener support requests. Sometimes it has to say "the same request as before" (in
a log line, a metrics event, or a key that stops a job doing one thing twice) without
writing down the request's reference, which can identify a listener. So it keeps a SHA-256
digest of the ID instead. Written as a service object:

```ruby
class PrivacyDigest
  def initialize(value) = @value = value
  def digest = @value && Digest::SHA256.hexdigest(@value.to_s)
end

key = "reply:#{PrivacyDigest.new(request.reference).digest}"
```

**The question.** The only method repeats the class name. `PrivacyDigest#digest` says
"a privacy digest, which you then ask for its digest". When the method restates the
class, ask which of the two is the real thing.

**The tempting fix is wrong.** The quick reshape keeps the verb and drops the object:

```ruby
module PrivacyDigest
  module_function

  def of(value) = value && Digest::SHA256.hexdigest(value.to_s)
end
```

That is a function returning a String under a constructor's name. Worse, it throws the
concept away. A privacy digest makes sense as a thing. A String doesn't know it's one.
Code that passes the digest around as a bare String is *stringly typed*: every
caller has to remember what the String means, and nothing stops it from being mixed
up with any other String.

**The reshape.** Make the instance *be* the digest:

```ruby
class PrivacyDigest
  def initialize(value)
    @hex = (Digest::SHA256.hexdigest(value.to_s).freeze unless value.nil?)
    freeze
  end

  def to_s = hex.to_s
  def absent? = hex.nil?

  def ==(other) = other.is_a?(PrivacyDigest) && other.hex == hex
  alias eql? ==

  def hash = [PrivacyDigest, hex].hash
  def inspect = "#<#{self.class} #{absent? ? 'absent' : hex}>"

  protected

  attr_reader :hex
end

key = "reply:#{PrivacyDigest.new(request.reference)}"
```

**Why.** Once the digest is an object, it can carry the rules that make it safe. It
keeps only the hex, so the ID it digests can't escape through `inspect` or `Marshal`.
Two digests of the same ID are equal, so events can still say "the same one" without
saying which. A missing ID is `absent?`, not the digest of an empty string. And a digest
is never equal to its own hex String, so the two can't be mixed up as hash keys. None of
that has anywhere to live in a function that returns a String. This is the invention
Wirfs-Brock means: a privacy digest doesn't exist in the world, and the program is
clearer because it exists in the code.

## A concept hiding behind a variable name

The digest at least had a class to rename. Usually the concept has nothing yet. The best
place to look for it is the name the code gives a result.

Say the app asks a language model for a JSON array, and the answer comes back cut off
in the middle of an element because it ran out of tokens. Every element before the cut
is complete, so the app keeps those: it finds the last `}` that closed a top-level
element and puts a `]` after it.

```ruby
class TruncatedArraySalvage
  def initialize(text) = @text = text

  def json
    boundary = last_complete_element_boundary
    boundary && "#{@text[0..boundary]}]"
  end

  private

  def last_complete_element_boundary
    @depth     = 0
    @in_string = false
    @escaped   = false
    @boundary  = nil
    # … walks @text, tracking bracket depth outside strings …
    @boundary
  end
end

salvaged = TruncatedArraySalvage.new(answer).json
salvaged && parse(salvaged)
```

**The question.** Read the left-hand side. The caller called it `salvaged`. Ask what the
variable is a ___ of. It is a salvaged array, and that noun has no class. The class that
does exist is named for the action of salvaging, and it keeps its scratch state in
instance variables that only one private method ever reads.

**The reshape.** Give the noun a class, and make the walk its private business:

```ruby
class SalvagedArray
  def initialize(cut_off_text)
    boundary = last_element_close(cut_off_text)
    @json = (boundary ? "#{cut_off_text[0..boundary]}]" : "").freeze
    freeze
  end

  def to_s = @json
  def empty? = @json == ""

  def inspect = "#<#{self.class} #{empty? ? 'empty' : "#{@json.length} chars"}>"

  private

  def last_element_close(text)
    depth = 0
    in_string = escaped = false
    boundary = nil
    # … the same walk, in locals …
    boundary
  end
end

salvaged = SalvagedArray.new(answer)
parse(salvaged.to_s) unless salvaged.empty?
```

**Why.** The caller now holds the thing it was already talking about. "Nothing to
salvage" is `empty?` instead of a `nil` the caller has to remember to check. The object
keeps only the JSON it salvaged, never the cut-off text, so it can be inspected or
logged without leaking the rest of the answer. The walk's state is in locals, where its
lifetime is visible.

A note on names, because this is where "Scanner" usually appears. A `Scan` or `Scanner`
is a process you step: you push it forward and ask where it got to, as with Ruby's
`StringScanner`. A calculation that happens to walk characters once is not a scanner.
Its concept is the result. If something ever needs to step the walk, that is the day it
becomes a scanner object.

Not every variable name turns into a class, and that is fine. Say a billing job does
this:

```ruby
overdue = invoices.select { _1.due_on < today && _1.unpaid? }
overdue.each { reminders.send_for(_1) }
```

Is `overdue` a thing with behaviour of its own, a collection that knows how to remind,
or total itself, or age itself into the next band? Maybe, maybe not. The habit is to
ask, of every helper, every constant table and every argument group that travels
together: what is this a ___ of? Most codebases never ask it. Asking it is how you find
the objects nobody has invented yet.

## A collaborator that only sequences effects

Now the examples start to touch the world, and journeys enter the picture.

Say a journey cleans up duplicate customer records. When it decides that several records
are one customer, it keeps one and absorbs the rest: it soft-deletes the duplicates, then
moves their orders onto the customer it kept. Written with a collaborator:

```ruby
class CustomerMerge
  include Journeying
  # …

  transact def absorb_duplicates!(duplicates:, into_customer_id:)
    duplicate_retirement.call(duplicates:, into_customer_id:)
  end

  def duplicate_retirement = DuplicateRetirement.new(customers:)
end

class DuplicateRetirement
  def initialize(customers:) = @customers = customers

  def call(duplicates:, into_customer_id:)
    retired = @customers.soft_delete(*duplicates, only_if_unchanged: true)
    Order.where(customer_id: retired).update_all(customer_id: into_customer_id)
    retired.size
  end
end
```

**The question.** What does `DuplicateRetirement` know that the journey doesn't?
Nothing. It holds the journey's own store, and its whole job is to do two writes in
order. It is a verb wearing a class. And because it sits behind one `transact`, the
journey records one effect where there are two.

Notice the memo, too. `def duplicate_retirement = DuplicateRetirement.new(…)` splits
build-then-send across two lines, so a reader (or a lint) sees `.call` on something
that looks like a collaborator handed in.

**The reshape.** Dissolve it into the journey that owns the effects. Each effect becomes
its own one-line handover, and the journey sequences them:

```ruby
class CustomerMerge
  include Journeying
  # …

  def absorb_duplicates(duplicates:, into_customer_id:)
    retire_duplicates(duplicates:, into_customer_id:)
    reassign_orders(retired: retired_among(duplicates), into_customer_id:)
  end

  def retired_among(duplicates) = customers.find(*duplicates.map(&:id)).select(&:deleted?).map(&:id)

  transact def retire_duplicates!(duplicates:, into_customer_id:)
    customers.soft_delete(*duplicates, only_if_unchanged: true).size
  end

  enact def reassign_orders!(retired:, into_customer_id:)
    Order.where(customer_id: retired).update_all(customer_id: into_customer_id)
  end
end
```

(Each handover also gets a `docket` line, naming its address and, for the transact, its
receipt. They are left out here; [chapter 5](05-enactments.md) covers them.)

**Why.** Each write is now declared where the journey declares all its writes, with its
own address and its own record. A retry replays the retirement's receipt instead of
soft-deleting again. The reasoning about retries belongs on `absorb_duplicates`, beside
the sequence it explains. Splitting the effects also forces a question the collaborator
hid. A receipt records an attempt, so it is small: here, a count. The second write can't
take its ids from the first, so it reads them back from the store. That turns out to be
the right answer anyway. A duplicate that some other writer changed in the meantime
wasn't deleted, so its orders stay where they are.

[Chapter 5](05-enactments.md) is the other half of this rule. An action is one statement,
and a single effect belongs in an `enact`, not in a class invented to hold it.

## A procedure that wants to be a journey

Say a notes app lets a user archive a note and then restore it. Restoring reads the
note, checks it is still archived, and writes it back as active, but only if nobody
changed it since the read. If somebody did, it reads again, and if the note was archived
again in the meantime, it tries once more.

```ruby
class NoteRestore
  def initialize(notes:)
    @notes = notes
  end

  def call(id)
    note = @notes.find(id)
    note ? answer_for(note) : :gone
  end

  private

  def answer_for(note, retries: 1)
    return :already_there if note.active?
    return :gone unless note.archived?

    written = @notes.activate(note, only_if_unchanged: true)
    return :restored if written

    after_a_race(note.id, retries:)
  end

  def after_a_race(id, retries:)
    now = @notes.find(id)
    return answer_for(now, retries: retries - 1) if now&.archived? && retries.positive?

    now&.active? ? :already_there : :gone
  end
end

# in the controller
outcome = NoteRestore.new(notes:).call(params[:id])
```

**The question.** Two questions, really. *Does it touch the world?* Yes: it reads the
store, writes to it, and reads it again. *Does it have steps?* Yes: read, check, write,
and on a race, reread and retry. A function reads only its input. This is a procedure,
and the class name says so. A verb-phrase name like `NoteRestore` practically yells: I
am a process with a persistent effect on the world.

A procedure broken into helper methods is a process, and a process is a journey
([A process is a journey](../adr/0001-a-process-is-a-journey.md)). It doesn't matter
that it runs inline in a controller, inside one request.

**The reshape.** A small synchronous journey, named for the process. This is a sketch of
its shape, not runnable code:

```ruby
class NoteRestoration
  include Journeying

  attr_reader :outcome

  private

  stage def read_note = …           # find it; settle :gone or :already_there, or go on
  stage def activate = …            # hand the write over and read its receipt
  stage def settle_after_a_race = … # read again if the write lost a race

  transact def activate_note!(note:) = … # the one write, as a handover
end

outcome = NoteRestoration.new(id: params[:id], …).traverse!.outcome
```

How the second attempt is addressed (it writes the same note twice) is a real design
question, and the sketch doesn't pretend to answer it.

**Why.** In `NoteRestore`, the story of the procedure lives in local variables and
method arguments, and it is gone at `return`. What did it read? What did it write? What
does a retry repeat? A journey answers those in its declarations: the steps are named
stages, the write is a handover the journey declares, and a spec walks it with the
journey harness ([chapter 16](16-testing.md)) instead of spying on a store.

### Comments that tell a retry story

The same smell gets bigger. Say an account is deleted and its records must be
anonymized: identifying columns blanked, totals kept for billing. An
`AccountAnonymization#call` first ends any job still running for the account, then
blanks the columns of everything else in one `update_all`, then raises if anything is
still running, because a job can start between those steps. Its header comment ends:
"every step here is safe to repeat".

When the comments explain what happens on a retry, the code is asking to be a journey,
which says what happens on a retry in its declarations instead.

If a decomposed procedure really won't be a journey, there is an order of second
choices. Next best is the value that names the concept. Here there is one: a
`Redaction`, a value that says which columns to clear and which to replace. So
`redaction.columns_for(rows)`, which returns the columns to write and writes nothing,
reads well. Last is the row set or the ActiveRecord class.
That is last because it is how a model comes to hold every behaviour anyone ever
associated with its rows, and grows to two thousand lines. Scopes, validations and
associations stay on the model as usual. It is procedures that don't belong there.

### A procedure passed in as a callable

Some procedures hide better. Say a checkout decides whether to accept an order, and
takes a block to run once the order is accepted:

```ruby
class CheckoutDecision
  def call(order, &commit)
    return refusal(order) if refused?(order)

    accept(order)
    commit&.call
  end
end
```

The controller hands it a block that builds an object and calls it:

```ruby
CheckoutDecision.new.call(order) { checkout_extras }

def checkout_extras
  CheckoutExtras.new(
    customer:,
    save_card: params[:save_card] == "1",
    subscribe: params[:subscribe] == "1"
  ).call
end

class CheckoutExtras
  def call
    remember_card if @save_card
    subscribe_to_newsletter if @subscribe
  end
  # … each one checks the customer's opt-in, then writes …
end
```

It looks like a pluggable policy: `CheckoutDecision` calls whatever block it was given.
But look at what `CheckoutExtras#call` does: two independent writes, each allowed only
while the customer's opt-in stands, in a window where the opt-in can be withdrawn between
the check and the write. That is pretty journey-shaped. A procedure is a journey however
it is passed around. The block stays the seam. What the block runs is the journey.

## When a plain function is right

Now the other direction. Not everything with steps is a process, and a journey that
touches nothing is overbuilt.

A show's notes are a tree of HTML nodes. Say the app needs the chapter links out of
one: the anchors whose `href` carries a `#t=` timestamp. Here is that selector written
as a journey:

```ruby
class ChapterLinkScan
  include Journeying

  attr_reader :chapter_links

  def initialize(notes_html:)
    @notes_html    = notes_html
    @chapter_links = []
  end

  private

  stage def scan
    @chapter_links = []
    scan_node(@notes_html)
  end
  # … scan_node recurses into child nodes …
end

chapter_links = ChapterLinkScan.new(notes_html: notes).traverse!.chapter_links
```

Its sibling, `ImageNodeScan`, has the same shape for inline images.

**The question.** Does it touch the world? It reads the notes it was given and answers
a reader. It asks no need, hands over no effect, and waits on nothing, and no journey
drives it. Below that line, a class is a calculation, whatever its step count. And it is
called a scan, but nothing steps it.

**The reshape.** Plain functions, on a module named for what they are about:

```ruby
module NotesNodes
  module_function

  def images(notes_html) = parseable_nodes(notes_html).filter_map {|node| image_in(node) }

  def chapter_links(notes_html) = parseable_nodes(notes_html).filter_map {|node| chapter_link_in(node) }

  private_class_method def parseable_nodes(node)
    return [node] unless node.children.any?

    [node, *node.children.flat_map {|child| parseable_nodes(child) }]
  rescue Nokogiri::XML::SyntaxError
    []
  end
  # …
end

chapter_links = NotesNodes.chapter_links(notes)
```

**Why.** It is a function of its input, so it is written as one. `images` and
`chapter_links` share one node walker, where the two scans each walked the nodes
themselves. The module is named for its domain, notes nodes, not for what it does
(`NodeScanner`) or for its category (`HtmlUtils`). A module named for its category
becomes a drawer for anything. And where a function lives goes in order: used in one
place, it stays a private method there. It earns a module when there's no room where it
was extracted, or it has more than one caller.

Two Ruby details are worth copying. `module_function` lets a caller either qualify a
function (`NotesNodes.images(notes)`) or include the module and call it bare. And
`private_class_method def …` puts the access modifier on the definition itself. `def`
returns the method's name, so the modifier can't drift away from the method it guards.

## When `.call` is right

`.call` belongs on a pluggable algorithm or policy: an object built in one place and
called in another, on whatever arrived. The receiving code doesn't know or care what
it was handed.

`CheckoutDecision`'s `commit&.call` above is the right shape for the seam. It calls
whatever block it was given. The seam and the thing plugged into it are judged
separately: the seam is fine, and what was plugged into it should be a journey.

A configured algorithm is the same shape. Say the app has a `Utf8Repair` that turns any
String into valid UTF-8, replacing what it can't read with a replacement character you
choose. It is built once, with its configuration, and called wherever it's needed:

```ruby
class Utf8Repair
  def initialize(replacement: "\u{FFFD}") = @replacement = replacement
  def call(text) = …

  DEFAULT = new
end

DROP_UNREADABLE = Utf8Repair.new(replacement: "")
# … elsewhere …
name = DROP_UNREADABLE.call(raw_name)
body = Utf8Repair::DEFAULT.call(raw_body)
```

The test is in the call sites: built somewhere else, called on a different line. A
default argument counts as built elsewhere. Built and called in the same expression, it
is the service object from the top of the chapter.

One more allowance. A method object, meaning one public method over a few private
helpers, is fine when the helpers are a real decomposition of a *function*. That is
often exactly what gets plugged into a policy seam. A method object that touches the
world is a procedure, and goes back to the journey section.

## Long journeys

A journey may be as long as its story
([A long journey may be long](../adr/0036-a-long-journey-may-be-long.md)). When a
class-length cop complains about a journey, the tempting fix is to move private methods
into small classes until the count drops:

```ruby
class OrderFulfillment
  include Journeying
  # …
  stage def notify
    ShipmentNotice.new(self).send_to { mailer.deliver(**_1) }
  end
end
```

A `ShipmentNotice` like that holds no concept. It is a verb moved out of the journey to
get under a line, and it folds back in. A line or method count says nothing about where
a journey's story divides, so it never decides one: a journey is exempt from size counts.
Look for a real seam by reading the itinerary instead: a section that takes a value in
and hands a product back. That section can become an excursion ([chapter 6](06-excursions.md)), a child
journey with its own stages that can be tested alone. Look harder for those seams than
feels natural. Never squeeze out a verb to satisfy a count.

When that section's writes are transacts that must survive a retry, hold the child by
value. The parent keeps it in a snapshot member, so the child's ledger, receipts and
all, rides the parent's own storage, and a redrive replays a write already asked
instead of asking it again. What one attempt works on is a member of neither journey:
the parent hands it in on every drive, through a method of the child's own:

```ruby
class OrderFulfillment
  include Journeying
  snapshot packing: Packing

  stage def pack
    packing = @packing ||= Packing.new
    return if packing.journey_finished?

    excurse(packing.rethread(lines: current_lines, warehouse:), on_error: :propagate)
  end
end
```

The guard is there because the framework refuses to step a journey that is over,
finished or failed. It skips only a finished child, whose receipts are already in the
parent's member. A failed child is driven anyway, so it meets that refusal instead of
passing for done.

## The questions, in order

When you have behaviour and no home for it, ask these in order and stop at the first
yes.

1. **Can you name what it produces, and say it aloud?** Then that is the class, and its
   instance is the thing. It builds itself with its own constructor.
2. **Does it touch the world?** That means a port, a store, the database, the clock,
   `ENV`, the network or telemetry. One effect is an `enact` or `transact` in the journey
   that needs it. Effects in steps are a journey, or an excursion of the journey that
   drives them.
3. **Is it an algorithm or policy that other code calls on whatever it was handed?**
   Then `.call` is its protocol. Build it elsewhere and hand it in.
4. **Is it a function of its input?** Put it where it is used, or on a module named for
   its domain. If it needs several helpers to stay legible, a method object is fine.

If none fits, you haven't found the concept yet. Go back to the first question, and
start with the variable names.

## The rules, in one place

For review, the same ground as a checklist.

1. **Extract concepts.** Something you can name and explain alone is an object you
   construct and then use. Its instance *is* the thing.
2. **Read the variable names.** The name a result is assigned to is often a concept that
   has no class yet.
3. **A value constructs itself.** A class method on the value is its constructor.
   `.of`, `.for`, `.to` and their kin return an instance. A function that answers data
   goes where it was extracted from, or onto a module named for its domain.
4. **No functions or procedures in class clothing.** Two shapes count: a thin
   `Foo.new(x).call` on one line, and a class-level `self.call`.
5. **`.call` belongs to a pluggable policy.** The object is built elsewhere and called on
   a different line.
6. **A method object is fine when it is a function**, meaning it doesn't touch the world
   and reads only its input. **A procedure decomposed into helpers is a journey.** A
   verb-phrase class name is the tell. That holds inline in a controller, and when the
   object is handed in as a callable.
7. **A collaborator that only sequences effects dissolves into the journey that owns
   them**, as one-line handovers.
8. **A decomposed procedure goes, in order of preference:** a journey, then the value
   that names the concept, then the row set or model, last.
9. **A `Scan`/`Scanner` is a process you step.** For a one-shot walk, model the result.
10. **Let long journeys be long, and look hard at excursing.** Reverse the verb-shaped
    satellites squeezed out to relieve size.

Without the journey framework, approximate journeys lightly: a composed method that calls
named step methods in a row, each written so it could become a stage later.

## Making it stick

A lint can hold the line on the mechanical shapes. Flag a class whose instances answer
one generic verb (`call`, `execute`, `perform`, `run`) when it answers that verb itself
or every caller builds it and sends it on the spot. Flag a sole public method that
restates the class name. Skip value types, mixins and protocol locations such as jobs
and listeners, and let a class with one public method over several private helpers pass
as a method object. Keep the service objects already written on an allowlist that only
shrinks, so a reshape has to delete its entry and a new one has nowhere to go.

That keeps the count from growing. It can't do the rest of the job:

- It counts helpers, so it can't tell a function from a procedure. `NoteRestore` and
  `CheckoutExtras` pass as method objects.
- It can't see a build hidden behind a memo, like `def duplicate_retirement = …` above.
- It can't see a class method that wears a constructor's name and answers a String by
  building an instance and returning its one answer.
- It can't ask what `overdue` is.

That part is review, and the questions above.

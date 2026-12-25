# Smallpress

A print-on-demand zine shop. A customer orders zines; the shop charges the
card, sends each title to a print vendor, waits for them all to finish, buys a
shipping label, and emails the customer. An order can be cancelled and
refunded until it ships.

The payment gateway, two print vendors and the shipping carrier are simulated
in `lib/`. Each keeps its records in its own database table, so the app runs
end to end with no network access.

## Setup

Commands run through the repository's `script/exec` wrapper, from this
directory:

    ../../script/exec bundle install
    ../../script/exec bin/rails db:prepare   # creates the database and loads the seeds
    ../../script/exec bundle exec rspec
    ../../script/exec env JOURNEY_SWEEP=strict bundle exec rspec   # fails when the sweep has a finding
    ../../script/exec bundle exec rubocop    # the Journey cops, over app/ and spec/

## Walking an order through

Start the server. Background jobs run inside the server process (the `:async`
adapter), so keep it running until the order ships.

    ../../script/exec PRINT_TURNAROUND_SECONDS=10 bin/rails server

Open http://localhost:3000, choose a quantity for a zine, and place the order.
The status page shows the order as it moves along; reload it to see progress:

1. The order is saved and its checkout is launched. A job charges the card,
   hands the order over to its fulfillment, and sends each title to the
   printer as a job of its own.
2. The print jobs are checked every 30 seconds. With a 10 second turnaround
   the first check finds them done. While some titles are still at the
   printer the page counts the ones that are done.
3. The parcel is weighed. A shipping label is bought for that weight and the
   order is shipped, with a tracking number.

Emails are written to `tmp/mails/`.

### Without the server

`bin/fulfill` places an order for the titles it is given and fulfills it in
its own process, with no job queue. It sleeps through the print runs, all of
them at once:

    ../../script/exec PRINT_TURNAROUND_SECONDS=2 PRINT_POLL_SECONDS=3 bin/fulfill "Moss Atlas" "Tide Tables"

`PRINT_POLL_SECONDS` is how long a print run waits before it asks the vendor
again; it is 30 when not set.

## Making things go wrong

| To see                                  | Do this                                                             |
| --------------------------------------- | ------------------------------------------------------------------- |
| A declined card                         | Pay with card token `tok_declined`                                  |
| A gateway timeout                       | Pay with a token starting `tok_flaky`; its first 2 charges time out |
| A job the first printer will not take   | Order "Misprint" (10 pages; the first vendor prints multiples of 4) |
| A job neither printer will take         | Order "Errata Slip" (7 pages; the second vendor prints even counts) |
| One title rejected among several        | Order "Misprint" with other zines; the others stay with the first vendor |
| An outage at the first print vendor     | `PrintVendor.simulate_outage(calls: 1)` in `bin/rails console`      |
| An outage the first vendor stays in     | `PrintVendor.simulate_outage(calls: 5)`                             |
| A job rejected after the vendor took it | `PrintVendor.reject(PrintVendor.jobs.last.reference)`               |
| A parcel with a copy missing            | `PackingScale.simulate_missing_copy` before the titles are printed  |
| A rate limit the fulfillment rides out  | `ShippingCarrier.simulate_rate_limit(calls: 3)`                     |
| A rate limit that snags the fulfillment | `ShippingCarrier.simulate_rate_limit(calls: 4)`                     |
| An account closed with orders in flight | `AccountClosure.start(customer_id: Customer.first.id)`              |
| The rows of runs long over, deleted     | `bin/rails runs:archive DAYS=0`                                     |

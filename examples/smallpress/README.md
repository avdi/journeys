# Smallpress

A print-on-demand zine shop. A customer orders zines; the shop charges the
card, sends the job to a print vendor, waits for the vendor to finish, buys a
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

## Walking an order through

Start the server. Background jobs run inside the server process (the `:async`
adapter), so keep it running until the order ships.

    ../../script/exec PRINT_TURNAROUND_SECONDS=10 bin/rails server

Open http://localhost:3000, choose a quantity for a zine, and place the order.
The status page shows the order as it moves along; reload it to see progress:

1. The order is saved and its fulfillment is launched. A job charges the card
   and sends the order to the printer.
2. The print job is checked every 30 seconds. With a 10 second turnaround the
   first check finds it done.
3. A shipping label is bought and the order is shipped, with a tracking number.

Emails are written to `tmp/mails/`.

## Making things go wrong

| To see                                  | Do this                                                             |
| --------------------------------------- | ------------------------------------------------------------------- |
| A declined card                         | Pay with card token `tok_declined`                                  |
| A gateway timeout                       | Pay with a token starting `tok_flaky`; its first 2 charges time out |
| A job the first printer will not take   | Order "Misprint" (10 pages; the first vendor prints multiples of 4) |
| A job neither printer will take         | Order "Errata Slip" (7 pages; the second vendor prints even counts) |
| An outage at the first print vendor     | `PrintVendor.simulate_outage(calls: 1)` in `bin/rails console`      |
| An outage the first vendor stays in     | `PrintVendor.simulate_outage(calls: 5)`                             |
| A job rejected after the vendor took it | `PrintVendor.reject(PrintVendor.jobs.last.reference)`               |
| A rate limit the fulfillment rides out  | `ShippingCarrier.simulate_rate_limit(calls: 3)`                     |
| A rate limit that snags the fulfillment | `ShippingCarrier.simulate_rate_limit(calls: 4)`                     |

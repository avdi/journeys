# Smallpress

A print-on-demand zine shop. A customer orders zines; the shop charges the
card, sends the job to a print vendor, waits for the vendor to finish, buys a
shipping label, and emails the customer. An order can be cancelled and
refunded until it ships.

The payment gateway, the print vendor and the shipping carrier are simulated
in `lib/`. Each keeps its records in its own database table, so the app runs
end to end with no network access.

This tree is built one chapter at a time by the guide in
`docs/guide/from-scratch/`.

## Setup

Commands run through the repository's `script/exec` wrapper, from this
directory:

    ../../script/exec bundle install
    ../../script/exec bin/rails db:prepare   # creates the database and loads the seeds
    ../../script/exec bundle exec rspec

## Making things go wrong

| To see                                  | Do this                                                             |
| --------------------------------------- | ------------------------------------------------------------------- |
| A declined card                         | Pay with card token `tok_declined`                                  |
| A gateway timeout                       | Pay with a token starting `tok_flaky`; its first 2 charges time out |
| A job the printer will not take         | Order "Misprint" (10 pages; page counts must be multiples of 4)     |
| A print vendor outage                   | `PrintVendor.simulate_outage(calls: 3)` in `bin/rails console`      |
| A job rejected after the vendor took it | `PrintVendor.reject(PrintVendor::Job.last.reference)`               |
| A rate-limited carrier                  | `ShippingCarrier.simulate_rate_limit(calls: 2)`                     |

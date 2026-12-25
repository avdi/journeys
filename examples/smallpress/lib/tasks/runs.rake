namespace :runs do
  desc "Delete the rows of runs that ended more than DAYS days ago (90 when not set)"
  task archive: :environment do
    RunArchive.sweep(ended_before: ENV.fetch("DAYS", 90).to_i.days.ago).each { |runs, rows| puts "#{runs}: #{rows}" }
  end
end

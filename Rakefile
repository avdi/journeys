# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"

RSpec::Core::RakeTask.new(:spec)
task default: :spec

TRACKED_LOCKFILES_PINNING_JOURNEYS = FileList["examples/*/Gemfile.lock"]

def cut_release(new_version)
  abort "#{new_version} is not a version like 0.1.1" unless Gem::Version.correct?(new_version)
  abort "commit or stash your changes first" unless `git status --porcelain`.empty?
  abort "cut releases from main" unless `git branch --show-current`.chomp == "main"

  old_version = Journeys::VERSION
  abort "#{new_version} is not newer than #{old_version}" unless Gem::Version.new(new_version) > Gem::Version.new(old_version)

  version_file = "lib/journeys/version.rb"
  File.write(version_file, File.read(version_file).sub(%("#{old_version}"), %("#{new_version}")))
  TRACKED_LOCKFILES_PINNING_JOURNEYS.each do |lockfile|
    File.write(lockfile, File.read(lockfile).gsub("journeys (#{old_version})", "journeys (#{new_version})"))
  end

  sh "git", "commit", "-q", "-m", "Version #{new_version}", version_file, *TRACKED_LOCKFILES_PINNING_JOURNEYS
  sh "git", "tag", "-a", "v#{new_version}", "-m", "journeys #{new_version}"
  sh "git", "push", "origin", "main", "v#{new_version}"
end

def bumped_version(part)
  major, minor, patch = Gem::Version.new(Journeys::VERSION).segments
  case part
  in :major then "#{major + 1}.0.0"
  in :minor then "#{major}.#{minor + 1}.0"
  in :patch then "#{major}.#{minor}.#{patch + 1}"
  end
end

desc "Bump to VERSION, commit, tag vVERSION and push; GitHub Actions publishes the gem"
task :cut, [:version] do |_task, args|
  cut_release(args.fetch(:version) { abort "usage: rake cut[0.1.1], or rake cut:patch / cut:minor / cut:major" })
end

namespace :cut do
  %i[patch minor major].each do |part|
    desc "Cut the next #{part} release (#{bumped_version(part)})"
    task(part) { cut_release(bumped_version(part)) }
  end
end

# Stands in for a second print shop. It glues single leaves, so it takes any even page count.
class PerfectBoundPress < PrintVendor
  PAGES_PER_SHEET = 2
end

# frozen_string_literal: true

namespace :retort do
  desc "List unreadable historical Retort detail IDs and reasons without showing usernames"
  task audit: :environment do
    scanned = skipped = entries = 0
    Retort::History.rows.find_each do |detail|
      scanned += 1
      result = Retort::History.decode(detail)
      if result.is_a?(Symbol)
        skipped += 1
        puts "post_detail_id=#{detail.id} reason=#{result}"
      else
        entries += result.last
      end
    end
    puts "rows=#{scanned} skipped=#{skipped} displayed_entries=#{entries}"
  end
end

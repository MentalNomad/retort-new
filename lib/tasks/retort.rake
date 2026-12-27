# frozen_string_literal: true

namespace :retort do
  desc "Preview the one-time Retort import or commit it with retort:import[apply]"
  task :import, [:mode] => :environment do |_, args|
    mode = args[:mode] || "preview"
    abort "Use retort:import or retort:import[apply]" if %w[preview apply].exclude?(mode)

    importer =
      Retort::Importer.new(apply: mode == "apply") do |id, reason|
        puts "post_detail_id=#{id} reason=#{reason}"
      end
    result = importer.run
    puts result.map { |key, value| "#{key}=#{value}" }.join(" ")
    abort "Enable retort_read_only and retry." if result[:status] == :requires_read_only
    abort "No changes committed. Check the source records." if result[:status] == :blocked
  end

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

# frozen_string_literal: true

module Retort
  class Importer
    POSTS_PER_BATCH = 500

    def initialize(apply: false, &on_problem)
      @apply = apply
      @on_problem = on_problem
      @report = {
        status: :preview,
        rows: 0,
        entries: 0,
        invalid_rows: 0,
        unresolved: 0,
        duplicates: 0,
        existing: 0,
        to_insert: 0,
        inserted: 0,
      }
    end

    def run
      Membership.transaction(requires_new: true) do
        # Serialize cutover with other imports and membership writes. Check the
        # marker under the lock so a later run can never resurrect withdrawn choices.
        DB.exec("LOCK TABLE retort_memberships IN SHARE ROW EXCLUSIVE MODE") if @apply
        if History.imported?
          @report[:status] = :already_imported
          next
        end
        if @apply && !SiteSetting.retort_read_only
          @report[:status] = :requires_read_only
          next
        end

        scan
        if @report[:rows].zero? || @report[:invalid_rows].positive? ||
             @report[:unresolved].positive?
          @report[:status] = :blocked
          raise ActiveRecord::Rollback
        end

        next unless @apply
        unless PluginStore.set(PLUGIN_NAME, History::IMPORT_KEY, true)
          raise "Retort import could not record completion"
        end
        @report[:status] = :imported
        @report[:inserted] = @report[:to_insert]
      end

      @report
    end

    private

    def scan
      History
        .rows
        .where(post_id: nil)
        .find_each do |row|
          @report[:rows] += 1
          problem(row, :missing_post)
        end

      # Keep every alias and both legacy formats for a post in the same batch.
      scope = History.rows.where.not(post_id: nil).distinct.order(:post_id)
      last_id = nil
      loop do
        posts = last_id ? scope.where("post_id > ?", last_id) : scope
        ids = posts.limit(POSTS_PER_BATCH).pluck(:post_id)
        break if ids.empty?
        process_posts(ids)
        last_id = ids.last
      end
    end

    def process_posts(ids)
      post_times = Post.with_deleted.where(id: ids).pluck(:id, :created_at).to_h
      records = []
      History
        .rows(ids)
        .order(:id)
        .each do |row|
          @report[:rows] += 1
          record = History.parse(row)
          if record.is_a?(Symbol)
            problem(row, record)
          elsif !post_times[row.post_id]
            problem(row, :missing_post)
          else
            records << [row, record]
          end
        end

      names =
        records
          .flat_map { |_, record| record.names }
          .map { |name| User.normalize_username(name) }
          .uniq
      accounts =
        User.where(username_lower: names).pluck(:username_lower, :id, :created_at).index_by(&:first)
      existing = Membership.where(post_id: ids).pluck(:post_id, :user_id, :emoji).to_set
      seen = Set.new
      inserts = []

      records.each do |row, record|
        emoji = Reactions.canonical_name(record.emoji) || record.emoji
        # Retort did not store an individual timestamp for each member.
        timestamp = post_times.fetch(row.post_id) + 10.minutes
        record.names.each do |name|
          @report[:entries] += 1
          account = accounts[User.normalize_username(name)]
          id = resolve(row, record, account)
          next unless id

          key = [row.post_id, id, emoji]
          if !seen.add?(key)
            @report[:duplicates] += 1
          elsif existing.include?(key)
            @report[:existing] += 1
          else
            inserts << {
              post_id: row.post_id,
              user_id: id,
              emoji: emoji,
              created_at: timestamp,
              updated_at: timestamp,
            }
          end
        end
      end

      @report[:to_insert] += inserts.size
      return unless @apply
      inserts.each_slice(1000) do |batch|
        result = Membership.insert_all!(batch, returning: %w[id])
        raise "Retort import count mismatch" if result.length != batch.size
      end
    end

    def resolve(row, record, account)
      if !account
        problem(row, :missing_user, :unresolved)
      elsif record.user_id && record.user_id != account[1]
        problem(row, :conflicting_user_id, :unresolved)
      elsif account[2] > row.updated_at
        problem(row, :account_newer_than_record, :unresolved)
      else
        account[1]
      end
    end

    def problem(row, reason, field = :invalid_rows)
      @report[field] += 1
      @on_problem&.call(row.id, reason)
      nil
    end
  end
end

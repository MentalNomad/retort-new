# frozen_string_literal: true

module Retort
  class Membership < ActiveRecord::Base
    self.table_name = "retort_memberships"

    # Copy distinct choices before Discourse deletes the source account.
    # Leave anonymous rows (user_id IS NULL) out of account operations.
    def self.merge_users!(source, target)
      return if source.id == target.id

      transaction do
        DB.exec(<<~SQL, source: source.id, target: target.id)
          INSERT INTO retort_memberships (post_id, user_id, emoji, created_at, updated_at)
          SELECT post_id, :target, emoji, created_at, CURRENT_TIMESTAMP
          FROM retort_memberships
          WHERE user_id = :source
          ON CONFLICT (post_id, user_id, emoji) DO NOTHING
        SQL
        where(user_id: source.id).delete_all
      end
    end
  end
end

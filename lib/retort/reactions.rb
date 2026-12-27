# frozen_string_literal: true

module Retort
  class Reactions
    def self.visible?(post, guardian)
      return false unless SiteSetting.retort_enabled && SiteSetting.enable_emoji
      return false unless guardian.authenticated?
      return false if post.trashed? || post.hidden? || !post.topic || post.topic.trashed?
      return false unless guardian.can_see?(post)

      category = post.topic.category&.name
      return true if category.blank?

      SiteSetting
        .retort_disabled_categories
        .split("|")
        .none? { |name| name.strip.casecmp?(category) }
    end

    def self.writable?(post, guardian)
      return false if SiteSetting.retort_read_only || !visible?(post, guardian)
      return false if guardian.user.silenced? || post.topic.archived? || post.topic.closed?

      guardian.can_create?(Post, post.topic)
    end

    def self.for_posts(ids, viewer)
      result = {}
      imported = History.imported?
      add_history(result, ids) unless imported

      aggregates = [
        :post_id,
        :emoji,
        Arel.sql("COUNT(*)"),
        Arel.sql("COALESCE(BOOL_OR(user_id = ?), FALSE)", viewer.id),
      ]
      memberships = Membership.where(post_id: ids)
      if imported
        # Only current account names can appear in tooltips. Deleted users still count.
        memberships = memberships.joins("LEFT JOIN users ON users.id = retort_memberships.user_id")
        aggregates << Arel.sql(
          "(ARRAY_AGG(users.username ORDER BY retort_memberships.id) FILTER (WHERE users.id IS NOT NULL))[1:2]",
        )
      end

      memberships
        .group(:post_id, :emoji)
        .pluck(*aggregates)
        .each do |post_id, emoji, count, selected, names|
          item = entry(result, post_id, emoji)
          item.merge!(count: count, selected: selected)
          item[:usernames] = names if names.present?
          if selected
            base, tone = emoji.split(":", 2)
            item[:aliases] = Array(Emoji.aliases[base]).map do |name|
              tone ? "#{name}:#{tone}" : name
            end
          end
        end

      result.transform_values { |by_emoji| by_emoji.values.sort_by { |item| item[:emoji] } }
    end

    def self.add_history(result, ids)
      History
        .rows(ids)
        .each do |detail|
          decoded = History.decode(detail)
          next if decoded.is_a?(Symbol)

          emoji, count = decoded
          # Resolve aliases for display only. Keep the original key in PostDetail.
          entry(result, detail.post_id, canonical_name(emoji) || emoji)[:historical_count] += count
        end
    end

    def self.set!(post, guardian, emoji, active)
      post.with_lock do
        raise Discourse::InvalidAccess unless writable?(post, guardian)
        next :invalid unless History.emoji_name?(emoji)

        user = guardian.user
        mine = Membership.where(post_id: post.id, user_id: user.id)
        # A retired or restricted emoji must still be removable by its owner.
        unless active
          key = canonical_name(emoji) || emoji
          key = emoji if key != emoji && mine.exists?(emoji: emoji)
          next mine.where(emoji: key).delete_all.positive?
        end

        canonical = allowed_name(emoji)
        next :invalid unless canonical
        next false if mine.exists?(emoji: canonical)

        rate_limit!(user)
        mine.delete_all unless SiteSetting.retort_allow_multiple_reactions
        mine.create!(emoji: canonical)
        true
      end
    end

    def self.entry(result, post_id, emoji)
      by_emoji = result[post_id] ||= {}
      by_emoji[emoji] ||= {
        emoji: emoji,
        historical_count: 0,
        count: 0,
        selected: false,
        artwork: Emoji[emoji].present?,
        allowed: allowed_name(emoji).present?,
      }
    end

    def self.canonical_name(name)
      return unless History.emoji_name?(name)
      emoji = Emoji[name]
      emoji.name + name[/:t[1-6]\z/].to_s if emoji
    end

    def self.allowed_name(name)
      canonical = canonical_name(name)
      return unless canonical
      denied = Emoji.denied
      return if denied&.include?(canonical.split(":").first) || denied&.include?(name)
      if SiteSetting.retort_limited_emoji_set
        allowed = SiteSetting.retort_allowed_emojis.split("|")
        return if allowed.none? { |entry| canonical_name(entry.strip) == canonical }
      end
      canonical
    end

    def self.rate_limit!(user)
      multiplier =
        case user.trust_level
        when 2
          SiteSetting.retort_tl2_max_per_day_multiplier
        when 3
          SiteSetting.retort_tl3_max_per_day_multiplier
        when 4
          SiteSetting.retort_tl4_max_per_day_multiplier
        else
          1
        end
      limit = (SiteSetting.retort_max_per_day * multiplier).to_i
      RateLimiter.new(user, "create_retort", limit, 1.day.to_i).performed!
    end

    private_class_method :entry, :add_history, :allowed_name, :rate_limit!
  end
end

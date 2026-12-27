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
      History
        .rows(ids)
        .each do |detail|
          decoded = History.decode(detail)
          next if decoded.is_a?(Symbol)

          emoji, count = decoded
          entry(result, detail.post_id, emoji)[:historical_count] += count
        end

      # Aggregate in PostgreSQL. No usernames or lists of user IDs leave the server.
      Membership
        .where(post_id: ids)
        .group(:post_id, :emoji)
        .pluck(
          :post_id,
          :emoji,
          Arel.sql("COUNT(*)"),
          Arel.sql("COALESCE(BOOL_OR(user_id = ?), FALSE)", viewer.id),
        )
        .each do |post_id, emoji, count, selected|
          entry(result, post_id, emoji).merge!(count: count, selected: selected)
        end

      result.transform_values { |by_emoji| by_emoji.values.sort_by { |item| item[:emoji] } }
    end

    def self.set!(post, guardian, emoji, active)
      post.with_lock do
        raise Discourse::InvalidAccess unless writable?(post, guardian)
        next :invalid unless History.emoji_name?(emoji)

        user = guardian.user
        mine = Membership.where(post_id: post.id, user_id: user.id)
        # Undo uses the exact stored key, even if an emoji was removed or restricted.
        next mine.where(emoji: emoji).delete_all.positive? unless active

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

    def self.allowed_name(name)
      emoji = Emoji[name]
      return if !emoji || Emoji.denied&.include?(emoji.name)
      canonical = emoji.name + name[/:t[1-6]\z/].to_s
      if SiteSetting.retort_limited_emoji_set
        allowed = SiteSetting.retort_allowed_emojis.split("|").map(&:strip)
        return unless allowed.include?(name) || allowed.include?(canonical)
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

    private_class_method :entry, :allowed_name, :rate_limit!
  end
end

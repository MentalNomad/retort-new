# frozen_string_literal: true

module Retort
  module History
    def self.rows(ids = nil)
      scope = PostDetail.where(extra: PLUGIN_NAME)
      scope = scope.where(post_id: ids) if ids
      scope.select(:id, :post_id, :key, :value)
    end

    # Return only a count and an emoji, or a reason for the private audit.
    # A username (even an exact match) does not prove current ownership.
    def self.decode(detail)
      key = detail.key.to_s
      value = detail.value
      return :empty unless value.is_a?(String) && value.present?

      if key.match?(/\Aretort_[0-9]+\z/)
        legacy_name, emoji, extra = value.split("|", 3)
        return :invalid_early_row if legacy_name.blank? || extra || !emoji_name?(emoji)
        return emoji, 1
      end

      return :unknown_key unless key.end_with?("|retort")
      emoji = key.delete_suffix("|retort")
      return :invalid_emoji unless emoji_name?(emoji)

      names = JSON.parse(value)
      return :invalid_array unless names.is_a?(Array) && names.any?
      return :invalid_username unless names.all? { |name| name.is_a?(String) && name.present? }

      [emoji, names.uniq.length]
    rescue JSON::ParserError, EncodingError, ArgumentError
      :invalid_json
    end

    def self.emoji_name?(name)
      name.is_a?(String) && name.match?(/\A[[:alnum:]_+.-]{1,100}(?::t[1-6])?\z/)
    end
  end
end

# frozen_string_literal: true

module Retort
  module History
    IMPORT_KEY = "history_import_completed"
    Record = Struct.new(:emoji, :names, :user_id)

    def self.imported?
      PluginStore.get(PLUGIN_NAME, IMPORT_KEY) == true
    end

    def self.rows(ids = nil)
      scope = PostDetail.where(extra: PLUGIN_NAME)
      scope = scope.where(post_id: ids) if ids
      scope.select(:id, :post_id, :key, :value, :updated_at)
    end

    # Ordinary reads only use counts. The opt-in importer needs the original entries.
    def self.decode(detail)
      record = parse(detail)
      return record if record.is_a?(Symbol)
      [record.emoji, record.names.uniq.length]
    end

    def self.parse(detail)
      key = detail.key.to_s
      value = detail.value
      return :empty unless value.is_a?(String) && value.present?

      if key.match?(/\Aretort_[0-9]+\z/)
        legacy_name, emoji, extra = value.split("|", 3)
        return :invalid_early_row if legacy_name.blank? || extra || !emoji_name?(emoji)
        return Record.new(emoji, [legacy_name], key.delete_prefix("retort_").to_i)
      end

      return :unknown_key unless key.end_with?("|retort")
      emoji = key.delete_suffix("|retort")
      return :invalid_emoji unless emoji_name?(emoji)

      names = JSON.parse(value)
      return :invalid_array unless names.is_a?(Array) && names.any?
      unless names.all? { |name| name.is_a?(String) && name.present? && !name.include?("\0") }
        return :invalid_username
      end

      Record.new(emoji, names, nil)
    rescue JSON::ParserError, EncodingError, ArgumentError
      :invalid_json
    end

    def self.emoji_name?(name)
      name.is_a?(String) && name.match?(/\A[[:alnum:]_+.-]{1,100}(?::t[1-6])?\z/)
    end
  end
end

# frozen_string_literal: true

# name: retort
# about: Emoji reactions in the Discourse post menu
# version: 3.1.0
# authors: James Kiesel (gdpelican), Robert Barrow, xmmdzr, MentalNomad
# url: https://github.com/MentalNomad/retort-new

enabled_site_setting :retort_enabled
register_asset "stylesheets/retort.scss"
register_svg_icon "far-face-smile"

module ::Retort
  PLUGIN_NAME = "retort"

  class Engine < ::Rails::Engine
    engine_name PLUGIN_NAME
    isolate_namespace Retort
  end
end

after_initialize do
  require_relative "lib/retort/history"
  require_relative "lib/retort/membership"
  require_relative "lib/retort/reactions"
  require_relative "lib/retort/importer"
  require_relative "app/controllers/retort/retorts_controller"

  # The ordinary plugin hook skips disabled sites. A merge must transfer the
  # source choices before the deletion FK makes their ownership unrecoverable.
  # rubocop:disable Discourse/Plugins/UsePluginInstanceOn
  DiscourseEvent.on(:merging_users) do |source, target|
    Retort::Membership.merge_users!(source, target)
  end
  # rubocop:enable Discourse/Plugins/UsePluginInstanceOn

  reloadable_patch do
    TopicView.on_preload do |view|
      next unless SiteSetting.retort_enabled && view.guardian.authenticated?
      next if view.posts.blank?

      ids = view.posts.select { |post| Retort::Reactions.visible?(post, view.guardian) }.map(&:id)
      view.set_preloaded_post_data(:retorts, Retort::Reactions.for_posts(ids, view.guardian.user))
    end
  end

  add_to_serializer(
    :post,
    :retorts,
    include_condition: -> { Retort::Reactions.visible?(object, scope) },
  ) do
    data =
      topic_view&.preloaded_post_data(:retorts) ||
        Retort::Reactions.for_posts([object.id], scope.user)
    data.fetch(object.id, [])
  end

  add_to_serializer(
    :post,
    :can_retort,
    include_condition: -> { Retort::Reactions.visible?(object, scope) },
  ) { Retort::Reactions.writable?(object, scope) }
end

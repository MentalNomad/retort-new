# frozen_string_literal: true

class Retort::RetortsController < ApplicationController
  requires_plugin Retort::PLUGIN_NAME

  before_action :ensure_logged_in
  before_action :load_post

  def show
    render json: {
             retorts: Retort::Reactions.for_posts([@post.id], current_user).fetch(@post.id, []),
             can_retort: Retort::Reactions.writable?(@post, guardian),
           }
  end

  def update
    raise Discourse::InvalidAccess unless Retort::Reactions.writable?(@post, guardian)
    active = params[:active].to_s
    raise Discourse::InvalidParameters.new(:active) unless %w[true false].include?(active)

    changed = Retort::Reactions.set!(@post, guardian, params[:retort], active == "true")
    return render_json_error(I18n.t("retort.invalid_emoji"), status: 422) if changed == :invalid

    publish_change if changed
    show
  end

  private

  def load_post
    @post = Post.find(params[:post_id])
    raise Discourse::InvalidAccess unless Retort::Reactions.visible?(@post, guardian)
  end

  def publish_change
    @post.publish_change_to_clients!(:retorts_changed, skip_topic_stats: true)
  rescue StandardError => e
    Rails.logger.warn("Retort refresh failed for post #{@post.id} (#{e.class})")
  end
end

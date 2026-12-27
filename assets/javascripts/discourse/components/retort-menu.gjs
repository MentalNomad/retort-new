import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import EmojiPickerContent from "discourse/components/emoji-picker/content";
import DMenu from "discourse/float-kit/components/d-menu";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { emojiUrlFor } from "discourse/lib/text";
import { i18n } from "discourse-i18n";
import { setRetort } from "../lib/retorts.js";

const RetortEmoji = <template>
  {{#if @item.artwork}}
    <img alt={{@item.emoji}} class="emoji" src={{emojiUrlFor @item.emoji}} />
  {{else}}
    <span>:{{@item.emoji}}:</span>
  {{/if}}
</template>;

export default class RetortMenu extends Component {
  static extraControls = true;

  static shouldRender({ post, state }) {
    return Boolean(
      state.currentUser &&
      !post.deleted &&
      !post.hidden &&
      Array.isArray(post.retorts) &&
      (post.can_retort || post.retorts.length)
    );
  }

  @service siteSettings;

  @tracked saving = false;

  get canReact() {
    const post = this.args.post;
    return (
      post.can_retort &&
      !this.siteSettings.retort_read_only &&
      !post.topic?.archived &&
      !post.topic?.closed
    );
  }

  get allowedEmojis() {
    return this.siteSettings.retort_allowed_emojis
      .split("|")
      .map((name) => name.trim())
      .filter(Boolean);
  }

  get reactions() {
    return (this.args.post.retorts || []).map((item) => ({
      ...item,
      interactive: this.canReact && (item.selected || item.allowed),
      title: this.reactionTitle(item),
      historyTitle: item.historical_count
        ? i18n("retort.history_count", {
            emoji: item.emoji,
            count: item.historical_count,
          })
        : null,
    }));
  }

  reactionTitle(item) {
    if (!item.count) {
      return null;
    }

    const title = i18n("retort.current", {
      emoji: item.emoji,
      count: item.count,
    });
    const names = item.usernames;
    if (!names?.length) {
      return title;
    }
    return `${title} — ${names.join(", ")}${item.count > names.length ? "…" : ""}`;
  }

  @action
  selectAllowed(emoji, close) {
    close();
    return this.toggle(emoji);
  }

  @action
  async toggle(emoji) {
    if (this.saving || !this.canReact) {
      return;
    }
    this.saving = true;
    const post = this.args.post;
    const selected = post.retorts.some(
      (item) =>
        item.selected && (item.emoji === emoji || item.aliases?.includes(emoji))
    );
    try {
      await setRetort(post, emoji, !selected);
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.saving = false;
    }
  }

  <template>
    <div class="post-retort-container">
      {{#if this.canReact}}
        <DMenu
          @ariaLabel={{i18n "retort.title"}}
          @disabled={{this.saving}}
          @groupIdentifier="emoji-picker"
          @icon="far-face-smile"
          @identifier={{if
            this.siteSettings.retort_limited_emoji_set
            "retort-picker"
            "emoji-picker"
          }}
          @maxWidth={{405}}
          @modalForMobile={{true}}
          @title={{i18n "retort.title"}}
          @triggerClass="retort btn-flat"
        >
          <:content as |menu|>
            {{#if this.siteSettings.retort_limited_emoji_set}}
              <div class="retort-picker">
                {{#each this.allowedEmojis as |emoji|}}
                  <button
                    class="btn btn-flat"
                    title={{emoji}}
                    type="button"
                    {{on "click" (fn this.selectAllowed emoji menu.close)}}
                  >
                    <img
                      alt={{emoji}}
                      class="emoji"
                      src={{emojiUrlFor emoji}}
                    />
                  </button>
                {{/each}}
              </div>
            {{else}}
              <EmojiPickerContent
                @close={{menu.close}}
                @context="topic"
                @didSelectEmoji={{this.toggle}}
              />
            {{/if}}
          </:content>
        </DMenu>
      {{/if}}

      {{#each this.reactions key="emoji" as |reaction|}}
        {{#if reaction.historical_count}}
          <span
            class="post-retort post-retort--history"
            title={{reaction.historyTitle}}
          >
            <span>{{i18n "retort.history"}}</span>
            <RetortEmoji @item={{reaction}} />
            <span
              class="post-retort__count"
            >{{reaction.historical_count}}</span>
          </span>
        {{/if}}

        {{#if reaction.count}}
          {{#if reaction.interactive}}
            <button
              aria-label={{reaction.title}}
              aria-pressed={{if reaction.selected "true" "false"}}
              class="post-retort"
              disabled={{this.saving}}
              title={{reaction.title}}
              type="button"
              {{on "click" (fn this.toggle reaction.emoji)}}
            >
              <RetortEmoji @item={{reaction}} />
              <span class="post-retort__count">{{reaction.count}}</span>
            </button>
          {{else}}
            <span
              class="post-retort {{if reaction.selected 'is-selected'}}"
              title={{reaction.title}}
            >
              <RetortEmoji @item={{reaction}} />
              <span class="post-retort__count">{{reaction.count}}</span>
            </span>
          {{/if}}
        {{/if}}
      {{/each}}
    </div>
  </template>
}

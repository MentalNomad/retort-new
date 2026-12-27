import { click, visit } from "@ember/test-helpers";
import { test } from "qunit";
import { cloneJSON } from "discourse/lib/object";
import topicFixtures from "discourse/tests/fixtures/topic";
import { parsePostData } from "discourse/tests/helpers/create-pretender";
import {
  acceptance,
  publishToMessageBus,
} from "discourse/tests/helpers/qunit-helpers";

const topicUrl = "/t/internationalization-localization/280";
const trigger = "#post_1 .post-controls button.retort";
const reaction = "#post_1 button.post-retort";

function setupTopic(needs, writable = true, imported = false) {
  needs.pretender((server, helper) => {
    const topic = cloneJSON(topicFixtures["/t/280/1.json"]);
    topic.details.can_create_post = writable;
    topic.post_stream.posts[0].can_retort = writable;
    topic.post_stream.posts[1].can_retort = writable;
    topic.post_stream.posts[0].retorts = imported
      ? [
          {
            emoji: "heart",
            count: 3,
            selected: true,
            artwork: true,
            usernames: ["Ada", "Lin"],
          },
        ]
      : [];
    topic.post_stream.posts[1].retorts = [
      { emoji: "retired", historical_count: 1, count: 0, artwork: false },
    ];
    server.get("/t/280.json", () => helper.response(topic));

    let retorts = [];
    server.post("/retorts/398.json", (request) => {
      const { retort, active } = parsePostData(request.requestBody);
      retorts =
        String(active) === "true"
          ? [{ emoji: retort, count: 1, selected: true, artwork: true }]
          : [];
      return helper.response({ retorts, can_retort: writable });
    });
    server.get("/retorts/398.json", () =>
      helper.response({
        retorts: [{ emoji: "wave", count: 2, artwork: true, allowed: true }],
        can_retort: writable,
      })
    );
  });
}

acceptance("Retort | post menu", function (needs) {
  needs.user();
  needs.settings({
    retort_enabled: true,
    retort_read_only: false,
    retort_limited_emoji_set: false,
  });
  setupTopic(needs);

  test("opens the core picker, reacts, and toggles off", async function (assert) {
    await visit(topicUrl);
    assert.dom(trigger).exists();
    assert.dom("#post_2 button.retort").exists();
    assert.dom("#post_3 button.retort").doesNotExist();
    await click(trigger);
    await click(".emoji-picker__section-emojis img.emoji");
    assert.dom(".emoji-picker").doesNotExist();
    assert.dom(reaction).hasAttribute("aria-pressed", "true");
    assert.dom(`${reaction} .post-retort__count`).hasText("1");
    await click(reaction);
    assert.dom(reaction).doesNotExist();
    assert.dom("#post_2 .post-retort__count").hasText("1");
  });

  test("refreshes only a loaded post after a topic message", async function (assert) {
    await visit(topicUrl);
    await publishToMessageBus("/topic/280", {
      id: 398,
      post_number: 1,
      type: "retorts_changed",
    });
    assert.dom(reaction).hasAttribute("aria-pressed", "false");
    assert.dom(`${reaction} .post-retort__count`).hasText("2");
  });
});

acceptance("Retort | mobile limited picker", function (needs) {
  needs.user();
  needs.mobileView();
  needs.settings({
    retort_enabled: true,
    retort_read_only: false,
    retort_limited_emoji_set: true,
    retort_allowed_emojis: "heart|wave",
  });
  setupTopic(needs);

  test("offers the configured set", async function (assert) {
    await visit(topicUrl);
    await click(trigger);
    assert.dom(".retort-picker button").exists({ count: 2 });
    await click('.retort-picker button[title="heart"]');
    assert.dom(`${reaction} img`).hasAttribute("alt", "heart");
  });
});

acceptance("Retort | history", function (needs) {
  needs.user();
  needs.settings({ retort_enabled: true, retort_read_only: true });
  setupTopic(needs, false);

  test("shows historical counts without controls or missing images", async function (assert) {
    await visit(topicUrl);
    assert.dom("button.retort, button.post-retort").doesNotExist();
    assert.dom("#post_2 .post-retort--history").includesText(":retired:");
    assert.dom("#post_2 .post-retort__count").hasText("1");
    assert.dom("#post_2 .post-retort--history img").doesNotExist();
  });
});

acceptance("Retort | imported reactions", function (needs) {
  needs.user();
  needs.settings({ retort_enabled: true, retort_read_only: true });
  setupTopic(needs, false, true);

  test("shows one selected count and current names while writes are paused", async function (assert) {
    await visit(topicUrl);
    assert.dom("#post_1 .post-retort--history").doesNotExist();
    assert.dom("#post_1 .post-retort__count").hasText("3");
    assert
      .dom("#post_1 .post-retort.is-selected")
      .hasAttribute("title", /Ada, Lin…/);
    assert.dom(trigger).doesNotExist();
    assert.dom(reaction).doesNotExist();
  });
});

acceptance("Retort | anonymous", function (needs) {
  needs.settings({ retort_enabled: true });
  setupTopic(needs);

  test("does not render a picker for guests", async function (assert) {
    await visit(topicUrl);
    assert.dom(trigger).doesNotExist();
  });
});

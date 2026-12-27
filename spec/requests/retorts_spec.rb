# frozen_string_literal: true

describe Retort::RetortsController do
  fab!(:user)
  fab!(:other_user, :user)
  fab!(:category)
  fab!(:topic) { Fabricate(:topic, category: category) }
  fab!(:post_record) { Fabricate(:post, topic: topic) }

  let(:path) { "/retorts/#{post_record.id}.json" }

  before { SiteSetting.retort_enabled = true }

  def react(emoji, active: true)
    post path, params: { retort: emoji, active: active }
  end

  def history(key, value)
    PostDetail.create!(post: post_record, key: key, extra: "retort", value: value)
  end

  def original_rows
    PostDetail
      .where(post_id: post_record.id)
      .order(:id)
      .pluck(:id, :key, :extra, :value, :updated_at)
  end

  it "requires login and omits the field for anonymous readers" do
    react("wave")
    expect(response.status).to eq(403)
    get "/posts/#{post_record.id}.json"
    expect(response.status).to eq(200)
    expect(response.parsed_body).not_to have_key("retorts")
  end

  context "when signed in" do
    before { sign_in(user) }

    it "starts in read-only mode and protects historical and current entries" do
      expect(SiteSetting.retort_read_only).to be(true)
      history("wave|retort", [user.username, other_user.username].to_json)
      # The writer stores Discourse's canonical name even for an alias in the picker.
      membership =
        Retort::Membership.create!(
          post_id: post_record.id,
          user_id: user.id,
          emoji: Emoji["wave"].name,
        )
      baseline = original_rows

      get path
      expect(response.status).to eq(200)
      expect(response.parsed_body["can_retort"]).to be(false)
      expect(response.parsed_body["retorts"].size).to eq(1)
      expect(response.parsed_body["retorts"].first).to include(
        "historical_count" => 2,
        "count" => 1,
        "selected" => true,
      )
      expect(response.body).not_to include(user.username)
      expect(response.body).not_to include(other_user.username)
      react("heart")
      expect(response.status).to eq(403)
      react("wave", active: false)
      expect(response.status).to eq(403)
      expect(Retort::Membership.pluck(:id)).to eq([membership.id])
      expect(original_rows).to eq(baseline)
    end

    it "serves one imported count and permits undo only after read-only mode ends" do
      history("heart|retort", [user.username, other_user.username].to_json)
      baseline = original_rows
      expect(Retort::Importer.new(apply: true).run[:status]).to eq(:imported)
      get "/t/#{topic.id}.json"
      items = response.parsed_body.dig("post_stream", "posts", 0, "retorts")
      expect(items.size).to eq(1)
      expect(items.first).to include("historical_count" => 0, "count" => 2, "selected" => true)
      expect(items.first["usernames"]).to contain_exactly(user.username, other_user.username)
      react("heart", active: false)
      expect(response.status).to eq(403)
      SiteSetting.retort_read_only = false
      react("heart", active: false)
      expect(response.parsed_body["retorts"].first).to include(
        "historical_count" => 0,
        "count" => 1,
        "selected" => false,
        "usernames" => [other_user.username],
      )
      expect(original_rows).to eq(baseline)
    end

    it "isolates invalid rows in topic, post and refresh responses" do
      history("wave|retort", '["OldName","OldName","Another"]')
      history("retort_31", "FormerName|wave")
      history("retort_32", "broken|heart|extra")
      history("removed_custom|retort", '["PrivateName"]')
      history("a|retort", "{")
      history("b|retort", "null")
      history("c|retort", "[1]")
      history("d|retort", '["OldName"," "]')
      history("e|retort", "{}")
      history("f|retort", '["OldName",1]')
      history("x|wrong", '["OldName"]')
      history("../bad|retort", '["OldName"]')
      baseline = original_rows

      get "/t/#{topic.id}.json"
      expect(response.status).to eq(200)
      first_post = response.parsed_body.dig("post_stream", "posts", 0)
      expected = first_post["retorts"]
      expect(first_post["can_retort"]).to be(false)
      expect(expected.pluck("emoji")).to eq(["removed_custom", Emoji["wave"].name])
      expect(expected.first).to include("artwork" => false, "historical_count" => 1)
      expect(expected.last).to include("historical_count" => 3, "selected" => false, "count" => 0)
      expect(expected.to_json).not_to match(/OldName|PrivateName|FormerName|usernames|user_id/)

      ["/posts/#{post_record.id}.json", path].each do |url|
        get url
        expect(response.status).to eq(200)
        expect(response.parsed_body["retorts"]).to eq(expected)
      end
      expect(original_rows).to eq(baseline)
    end

    context "with writes enabled" do
      before { SiteSetting.retort_read_only = false }

      it "never claims, changes or removes legacy rows even in single-reaction mode" do
        history("wave|retort", [user.username].to_json)
        history("retort_#{user.id}", "#{user.username}|heart")
        history("rocket|retort", "not json")
        baseline = original_rows
        SiteSetting.retort_allow_multiple_reactions = false
        react("wave", active: false)
        expect(response.parsed_body["retorts"].last["selected"]).to be(false)
        react("wave")
        expect(response.parsed_body["retorts"].last).to include(
          "selected" => true,
          "historical_count" => 1,
          "count" => 1,
        )
        react("rocket")
        expect(response.status).to eq(200)
        expect(Retort::Membership.pluck(:emoji)).to eq(["rocket"])
        react("rocket", active: false)
        expect(original_rows).to eq(baseline)
      end

      it "requires explicit intent and makes repeated additions and removals harmless" do
        post path, params: { retort: "heart" }
        expect(response.status).to eq(400)
        2.times { react("heart") }
        expect(response.status).to eq(200)
        get path
        expect(response.parsed_body["can_retort"]).to be(true)
        expect(response.parsed_body["retorts"].first).to include(
          "count" => 1,
          "historical_count" => 0,
          "selected" => true,
        )
        2.times { react("heart", active: false) }
        expect(response.parsed_body["retorts"]).to be_empty
        expect(PostDetail.exists?(post: post_record, extra: "retort")).to be(false)
      end

      it "keeps selection by account ID through renames and username reuse" do
        react("wave")
        previous = user.username
        user.update!(username: "anon934521")
        other_user.update!(username: previous)
        get path
        expect(response.parsed_body["retorts"].first["selected"]).to be(true)
        expect(response.body).not_to include(previous)
        expect(response.body).not_to include("anon934521")

        sign_in(other_user)
        post path, params: { retort: "wave", active: false, user_id: user.id }
        expect(response.parsed_body["retorts"].first).to include("selected" => false, "count" => 1)
        react("wave")
        expect(response.parsed_body["retorts"].first).to include("selected" => true, "count" => 2)
      end

      it "resolves aliases for display, the allowlist and undo without rewriting history" do
        history("wave|retort", '["Earlier"]')
        baseline = original_rows
        SiteSetting.retort_limited_emoji_set = true
        SiteSetting.retort_allowed_emojis = "wave|heart"
        canonical = Emoji["wave"].name
        react("wave")
        react(canonical)
        expect(response.status).to eq(200)
        entries = response.parsed_body["retorts"]
        expect(entries.size).to eq(1)
        expect(entries.first).to include(
          "emoji" => canonical,
          "count" => 1,
          "historical_count" => 1,
        )
        react("wave", active: false)
        expect(response.parsed_body["retorts"].first).to include(
          "count" => 0,
          "historical_count" => 1,
        )
        expect(original_rows).to eq(baseline)
      end

      it "lets owners withdraw a restricted or retired choice" do
        react("heart")
        SiteSetting.emoji_deny_list = "heart"
        react("heart", active: false)
        expect(response.parsed_body["retorts"]).to be_empty
        Retort::Membership.create!(post_id: post_record.id, user_id: user.id, emoji: "old_custom")
        react("old_custom", active: false)
        expect(response.parsed_body["retorts"]).to be_empty
      end

      it "displays counts on closed or archived topics without accepting edits" do
        history("wave|retort", '["Previous"]')
        %i[closed archived].each do |flag|
          topic.update!(flag => true)
          get path
          expect(response.parsed_body["can_retort"]).to be(false)
          expect(response.parsed_body["retorts"].first["historical_count"]).to eq(1)
          react("wave")
          expect(response.status).to eq(403)
          topic.update!(flag => false)
        end
      end

      it "supports multiple reactions and switches to a single reaction when configured" do
        react("heart")
        react("wave")
        expect(response.parsed_body["retorts"].pluck("emoji")).to eq(["heart", Emoji["wave"].name])
        SiteSetting.retort_allow_multiple_reactions = false
        react("rocket")
        expect(response.parsed_body["retorts"].pluck("emoji")).to eq(["rocket"])
      end

      it "enforces the allowlist, rejects malformed input and respects denied emojis" do
        SiteSetting.retort_limited_emoji_set = true
        SiteSetting.retort_allowed_emojis = "wave|heart"
        react("wave")
        expect(response.status).to eq(200)
        react("rocket")
        expect(response.status).to eq(422)
        SiteSetting.retort_limited_emoji_set = false
        SiteSetting.emoji_deny_list = "heart"
        ["heart", "not_an_actual_retort_emoji", "wave|retort", ["wave"], ""].each do |invalid|
          react(invalid)
          expect(response.status).to eq(422)
        end
      end

      it "blocks both reads and writes for private posts the user cannot see" do
        private_topic =
          Fabricate(:private_message_topic, user: other_user, recipient: Fabricate(:user))
        private_post = Fabricate(:post, topic: private_topic, user: other_user)
        private_path = "/retorts/#{private_post.id}.json"
        get private_path
        expect(response.status).to eq(403)
        post private_path, params: { retort: "heart" }
        expect(response.status).to eq(403)
        expect(PostDetail.exists?(post: private_post, extra: "retort")).to be(false)
      end

      it "respects disabled categories regardless of case" do
        SiteSetting.retort_disabled_categories = "Other|#{category.name.upcase}"
        react("heart")
        expect(response.status).to eq(403)
        get "/posts/#{post_record.id}.json"
        expect(response.parsed_body).not_to have_key("retorts")
      end

      it "disallows reactions on archived topics" do
        topic.update!(archived: true)
        react("wave")
        expect(response.status).to eq(403)
      end

      it "disables the API and post field when the plugin is off" do
        SiteSetting.retort_enabled = false
        react("heart")
        expect(response.status).to eq(404)
        get "/posts/#{post_record.id}.json"
        expect(response.status).to eq(200)
        expect(response.parsed_body).not_to have_key("retorts")
      end

      it "does not let a silenced user react" do
        user.update!(silenced_till: 1.day.from_now)
        react("heart")
        expect(response.status).to eq(403)
      end

      it "rejects missing posts" do
        post "/retorts/0.json", params: { retort: "wave" }
        expect(response.status).to eq(404)
      end
    end
  end
end

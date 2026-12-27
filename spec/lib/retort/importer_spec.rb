# frozen_string_literal: true

describe Retort::Importer do
  fab!(:user)
  fab!(:other_user, :user)
  fab!(:post) { Fabricate(:post, created_at: Time.utc(2018, 12, 31, 23, 55, 17)) }
  fab!(:reply) { Fabricate(:post, topic: post.topic, created_at: Time.utc(2019, 3, 24, 5, 4, 3)) }

  before { SiteSetting.retort_read_only = true }

  def detail(record, key, value)
    PostDetail.create!(post: record, key: key, value: value, extra: "retort")
  end

  def snapshot
    PostDetail
      .where(extra: "retort")
      .order(:id)
      .pluck(:id, :post_id, :key, :value, :created_at, :updated_at)
  end

  it "previews without writes and assigns both timestamps from each original post" do
    detail(post, "wave|retort", [user.username, other_user.username, user.username].to_json)
    detail(post, "retort_#{user.id}", "#{user.username}|waving_hand")
    detail(reply, "retort_#{user.id}", "#{user.username}|wave")
    detail(reply, "retired_custom|retort", [user.username.upcase].to_json)
    original = snapshot
    SiteSetting.retort_allow_multiple_reactions = false
    SiteSetting.retort_limited_emoji_set = true
    SiteSetting.retort_allowed_emojis = "heart"

    expect(described_class.new.run).to include(
      status: :preview,
      rows: 4,
      entries: 6,
      duplicates: 2,
      to_insert: 4,
      inserted: 0,
    )
    expect(Retort::Membership.count).to eq(0)
    expect(Retort::History.imported?).to be(false)

    result = described_class.new(apply: true).run
    expect(result).to include(status: :imported, inserted: 4, existing: 0)
    expect(Retort::History.imported?).to be(true)
    expect(snapshot).to eq(original)
    expect(SiteSetting.retort_read_only).to be(true)

    [post, reply].each do |record|
      members = Retort::Membership.where(post_id: record.id)
      expect(members.size).to eq(2)
      expected = record.reload.created_at + 600.seconds
      expect(members.pluck(:created_at, :updated_at).uniq).to eq([[expected, expected]])
    end
    expect(Retort::Membership.where(post_id: post.id).pluck(:user_id)).to contain_exactly(
      user.id,
      other_user.id,
    )
    expect(Retort::Membership.where(post_id: reply.id).pluck(:emoji)).to contain_exactly(
      Emoji["wave"].name,
      "retired_custom",
    )
  end

  it "keeps real timestamps on existing choices and never reimports a withdrawal" do
    detail(post, "heart|retort", [user.username, other_user.username].to_json)
    existing = Retort::Membership.create!(post_id: post.id, user_id: user.id, emoji: "heart")
    original_times = existing.reload.attributes.slice("created_at", "updated_at")
    result = described_class.new(apply: true).run
    expect(result).to include(status: :imported, existing: 1, inserted: 1)
    expect(existing.reload.attributes.slice("created_at", "updated_at")).to eq(original_times)

    Retort::Membership.where(user_id: other_user.id).delete_all
    expect(described_class.new(apply: true).run).to include(status: :already_imported, inserted: 0)
    expect(Retort::Membership.pluck(:id)).to eq([existing.id])
    reactions = Retort::Reactions.for_posts([post.id], user).fetch(post.id)
    expect(reactions.size).to eq(1)
    expect(reactions.first).to include(
      count: 1,
      historical_count: 0,
      selected: true,
      usernames: [user.username],
    )
    user.update!(username: "NewRetortName")
    expect(Retort::Reactions.for_posts([post.id], user).fetch(post.id).first[:usernames]).to eq(
      ["NewRetortName"],
    )
  end

  it "reports bad records by ID and rolls back every insertion on an unresolved import" do
    detail(post, "heart|retort", [user.username].to_json)
    missing = detail(reply, "wave|retort", ["MissingFormerAccount"].to_json)
    invalid = detail(post, "rocket|retort", "{")
    mismatch = detail(reply, "retort_#{other_user.id}", "#{user.username}|heart")
    reused = detail(reply, "rocket|retort", [user.username].to_json)
    reused.update!(updated_at: user.created_at - 1.day)
    original = snapshot
    problems = []
    result = described_class.new(apply: true) { |id, reason| problems << [id, reason] }.run
    expect(result).to include(
      status: :blocked,
      invalid_rows: 1,
      unresolved: 3,
      to_insert: 1,
      inserted: 0,
    )
    expect(problems).to contain_exactly(
      [missing.id, :missing_user],
      [invalid.id, :invalid_json],
      [mismatch.id, :conflicting_user_id],
      [reused.id, :account_newer_than_record],
    )
    expect(Retort::History.imported?).to be(false)
    expect(Retort::Membership.count).to eq(0)
    expect(snapshot).to eq(original)
  end

  it "requires read-only mode to apply and never switches an empty site" do
    expect(described_class.new(apply: true).run[:status]).to eq(:blocked)
    detail(post, "wave|retort", [user.username].to_json)
    SiteSetting.retort_read_only = false
    expect(described_class.new(apply: true).run[:status]).to eq(:requires_read_only)
    expect(described_class.new.run[:status]).to eq(:preview)
    expect(Retort::History.imported?).to be(false)
    expect(Retort::Membership.count).to eq(0)
  end
end

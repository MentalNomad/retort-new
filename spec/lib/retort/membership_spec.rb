# frozen_string_literal: true

describe Retort::Membership do
  fab!(:post)
  fab!(:source, :user)
  fab!(:target, :user)

  def add(user, emoji)
    described_class.create!(post_id: post.id, user_id: user.id, emoji: emoji)
  end

  it "transfers memberships and collapses exact duplicates when accounts merge" do
    add(source, "heart")
    add(source, "wave")
    add(target, "heart")
    SiteSetting.retort_enabled = false
    DiscourseEvent.trigger(:merging_users, source, target)
    expect(described_class.where(user_id: source.id)).to be_empty
    expect(described_class.where(user_id: target.id).pluck(:emoji)).to contain_exactly(
      "heart",
      "wave",
    )
  end

  it "keeps the count without exposing a former name after Discourse anonymizes the account" do
    old_name = source.username
    add(source, "heart")
    UserAnonymizer.make_anonymous(source)

    expect(source.reload.username).not_to eq(old_name)
    items = Retort::Reactions.for_posts([post.id], target).fetch(post.id)
    expect(items.first).to include(count: 1, selected: false)
    expect(items.to_json).not_to include(old_name)
    expect(items.to_json).not_to include(source.username)
  end

  it "retains an anonymous count after deletion and cleans up when a post is purged" do
    membership = add(source, "heart")
    source.delete
    expect(membership.reload.user_id).to be_nil
    item = Retort::Reactions.for_posts([post.id], target).fetch(post.id).first
    expect(item).to include(count: 1, selected: false)
    Post.where(id: post.id).delete_all
    expect(described_class.exists?(id: membership.id)).to be(false)
  end
end

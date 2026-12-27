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

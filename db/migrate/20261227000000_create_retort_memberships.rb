# frozen_string_literal: true

class CreateRetortMemberships < ActiveRecord::Migration[7.0]
  def change
    create_table :retort_memberships do |t|
      t.integer :post_id, null: false
      t.integer :user_id
      t.string :emoji, null: false
      t.timestamps null: false
    end

    add_index :retort_memberships, %i[post_id user_id emoji], unique: true
    add_index :retort_memberships, :user_id
    add_foreign_key :retort_memberships, :posts, on_delete: :cascade
    add_foreign_key :retort_memberships, :users, on_delete: :nullify
  end
end

import { apiInitializer } from "discourse/lib/api";
import RetortMenu from "../components/retort-menu.gjs";
import { refreshRetorts } from "../lib/retorts.js";

export default apiInitializer((api) => {
  const settings = api.container.lookup("service:site-settings");
  if (!settings.retort_enabled || !settings.enable_emoji) {
    return;
  }

  api.addTrackedPostProperties("retorts", "can_retort");
  api.registerValueTransformer(
    "post-menu-buttons",
    ({ value: buttons, context: { buttonKeys } }) => {
      buttons.add("retort", RetortMenu, { before: buttonKeys.REPLIES });
    }
  );

  api.registerCustomPostMessageCallback(
    "retorts_changed",
    async (controller, { id, post_number }) => {
      const post = controller.shouldRenderNestedView
        ? controller.nestedController?.postRegistry.get(post_number)
        : controller.model?.postStream?.findLoadedPost(id);

      if (post?.id !== id || !post.retorts) {
        return;
      }

      await refreshRetorts(post);
    }
  );
});

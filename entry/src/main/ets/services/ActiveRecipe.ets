import { ConcordCore } from './ConcordCore';
import { RpcParams } from './JsonRpc';
import { buildRecipeForProfile, profileApplyPending } from './ProfileApi';
import { RecipeHooks } from './Recipe';
import { ProfilesState } from './state/ProfilesState';

/** Explicit feature edits use the pending values, even before preferences reach disk.
 * Keep this dependency one-way: the core only knows RecipeHooks, never feature state.
 */
export async function applyActiveRecipe(inbound: RpcParams | null, mitm: RpcParams | null = null,
  capture: boolean | null = null): Promise<boolean> {
  const profiles = ProfilesState.ensure();
  const item = profiles.selected();
  if (item === null || item.path === '') {
    return false;
  }
  const error = await profiles.ensureDecrypted(item);
  if (error !== '') {
    throw new Error(error);
  }
  if (profiles.selected() !== item || profileApplyPending()) {
    throw new Error('Selected profile changed');
  }
  const recipe = buildRecipeForProfile(item, profiles.recipeOptionsFor(item));
  await ConcordCore.get().applyCompose(RecipeHooks.forProfile(recipe.toJson(), item.id),
    profiles.currentSelection(), inbound, mitm, capture);
  return true;
}

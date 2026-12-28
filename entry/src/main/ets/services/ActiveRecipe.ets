import { ConcordCore, Params } from './ConcordCore';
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
  const options = RecipeHooks.applyOptions();
  if (capture !== null) {
    options['mitmCapture'] = capture;
  }
  const setup = new Params()
    .set('compose', RecipeHooks.forApply(RecipeHooks.forProfile(recipe.toJson(), item.id), mitm))
    .set('selection', profiles.currentSelection())
    .set('options', options)
    .set('tailscaleInbound', inbound === null ? RecipeHooks.tailscaleInbound() : inbound)
    .build();
  const source = new Params().set('compose', setup).build();
  await ConcordCore.get().request('config.apply', new Params().set('source', source).build(), 180000);
  return true;
}

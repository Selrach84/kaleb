<script setup>
import { computed, onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRouter } from 'vue-router';
import { useAlert } from 'dashboard/composables';
import KalebAPI from 'dashboard/api/kaleb';

const { t } = useI18n();
const router = useRouter();

const providers = ref([]);
const summary = ref({ total: 0, connected: 0, healthy: 0, needs_attention: 0 });
const loading = ref(true);
const saving = ref('');
const openForm = ref('');
const formValues = reactive({});

const groupedProviders = computed(() => {
  const groups = {};
  providers.value.forEach(provider => {
    groups[provider.category] = groups[provider.category] || [];
    groups[provider.category].push(provider);
  });
  return groups;
});

const labelFor = field =>
  field
    .split('_')
    .map(word => word.charAt(0).toUpperCase() + word.slice(1))
    .join(' ');

const load = async () => {
  loading.value = true;
  try {
    const { data } = await KalebAPI.getCatalog();
    providers.value = data.providers;
    summary.value = data.summary;
  } catch (error) {
    useAlert(error?.response?.data?.error || t('KALEB.ERROR_CATALOG'));
  } finally {
    loading.value = false;
  }
};

const toggleForm = provider => {
  formValues[provider.key] = {};
  openForm.value = openForm.value === provider.key ? '' : provider.key;
};

const connect = async provider => {
  saving.value = provider.key;
  const payload = { ...formValues[provider.key] };
  // Drop blank optional fields so the API reports missing ones explicitly.
  Object.keys(payload).forEach(key => {
    if (!payload[key]) delete payload[key];
  });

  try {
    await KalebAPI.connect({ provider_key: provider.key, connection: payload });
    useAlert(t('KALEB.TOAST_CONNECTED', { name: provider.name }));
    openForm.value = '';
    await load();
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('KALEB.ERROR_CONNECT', { name: provider.name })
    );
  } finally {
    saving.value = '';
  }
};

const disconnect = async connection => {
  saving.value = connection.provider_key;
  try {
    await KalebAPI.disconnect(connection.id);
    useAlert(t('KALEB.TOAST_DISCONNECTED'));
    await load();
  } catch (error) {
    useAlert(error?.response?.data?.error || t('KALEB.ERROR_DISCONNECT'));
  } finally {
    saving.value = '';
  }
};

const recheck = async connection => {
  try {
    await KalebAPI.recheck(connection.id);
    await load();
  } catch (error) {
    useAlert(t('KALEB.TOAST_RECHECK_FAILED'));
  }
};

const openNativeSetup = provider => {
  router.push({
    name: 'settings_inboxes_page_channel',
    params: {
      accountId: router.currentRoute.value.params.accountId,
      sub_page: provider.wizard_key,
    },
  });
};

const statusClass = status =>
  ({
    ok: 'bg-green-100 text-green-800',
    pending: 'bg-yellow-100 text-yellow-800',
    reauth_required: 'bg-orange-100 text-orange-800',
    error: 'bg-red-100 text-red-800',
  })[status] || 'bg-slate-100 text-slate-700';

onMounted(load);
</script>

<template>
  <div class="h-full overflow-auto">
    <div class="mx-auto max-w-5xl px-6 py-8">
      <header class="mb-6">
        <h1 class="text-xl font-semibold text-slate-900">
          {{ t('KALEB.TITLE') }}
        </h1>
        <p class="mt-1 text-sm text-slate-600">{{ t('KALEB.SUBTITLE') }}</p>
        <div class="mt-4 flex gap-3 text-sm">
          <span class="rounded-full bg-green-100 px-3 py-1 text-green-800">
            {{ t('KALEB.CONNECTED_COUNT', summary) }}
          </span>
          <span
            class="rounded-full px-3 py-1"
            :class="
              summary.needs_attention
                ? 'bg-orange-100 text-orange-800'
                : 'bg-slate-100 text-slate-700'
            "
          >
            {{ t('KALEB.NEED_ATTENTION', summary) }}
          </span>
        </div>
      </header>

      <p v-if="loading" class="text-sm text-slate-500">
        {{ t('KALEB.LOADING') }}
      </p>

      <section
        v-for="(group, category) in groupedProviders"
        :key="category"
        class="mb-8"
      >
        <h2
          class="mb-3 text-xs font-semibold uppercase tracking-wide text-slate-500"
        >
          {{ category }}
        </h2>

        <div class="space-y-3">
          <article
            v-for="provider in group"
            :key="provider.key"
            class="rounded-lg border border-slate-200 bg-white p-4"
            :data-kaleb-provider="provider.key"
          >
            <div class="flex items-start justify-between gap-4">
              <div>
                <h3 class="text-sm font-semibold text-slate-900">
                  {{ provider.name }}
                </h3>
                <p class="mt-0.5 text-sm text-slate-600">
                  {{ provider.blurb }}
                </p>
                <div class="mt-2 flex flex-wrap gap-2">
                  <span
                    v-for="connection in provider.connections"
                    :key="connection.id"
                    class="inline-flex items-center gap-2 rounded-full px-2.5 py-0.5 text-xs"
                    :class="statusClass(connection.status)"
                  >
                    {{ connection.label || connection.external_ref }}
                    <span>{{ connection.status }}</span>
                    <button class="underline" @click="recheck(connection)">
                      {{ t('KALEB.RECHECK') }}
                    </button>
                    <button class="underline" @click="disconnect(connection)">
                      {{ t('KALEB.DISCONNECT') }}
                    </button>
                  </span>
                </div>
              </div>

              <div class="shrink-0">
                <button
                  v-if="!provider.connected && provider.direct"
                  class="rounded-md bg-slate-900 px-3 py-1.5 text-sm font-medium text-white"
                  :disabled="saving === provider.key"
                  @click="toggleForm(provider)"
                >
                  {{ t('KALEB.CONNECT') }}
                </button>
                <button
                  v-else-if="!provider.connected"
                  class="rounded-md border border-slate-300 px-3 py-1.5 text-sm font-medium text-slate-700"
                  @click="openNativeSetup(provider)"
                >
                  {{ t('KALEB.SETUP_IN_CHATWOOT') }}
                </button>
                <span v-else class="text-sm font-medium text-green-700">
                  {{ t('KALEB.CONNECTED') }}
                </span>
              </div>
            </div>

            <form
              v-if="openForm === provider.key"
              class="mt-4 grid gap-3 border-t border-slate-100 pt-4 sm:grid-cols-2"
              @submit.prevent="connect(provider)"
            >
              <label
                v-for="field in provider.requires"
                :key="field"
                class="text-sm text-slate-700"
              >
                <span class="mb-1 block">{{ labelFor(field) }}</span>
                <input
                  v-model="formValues[provider.key][field]"
                  :name="field"
                  class="w-full rounded-md border border-slate-300 px-3 py-1.5 text-sm"
                  :placeholder="labelFor(field)"
                />
              </label>
              <div class="sm:col-span-2">
                <button
                  type="submit"
                  class="rounded-md bg-slate-900 px-3 py-1.5 text-sm font-medium text-white"
                  :disabled="saving === provider.key"
                >
                  {{
                    saving === provider.key
                      ? t('KALEB.CONNECTING')
                      : t('KALEB.CONNECT_ONCE')
                  }}
                </button>
              </div>
            </form>
          </article>
        </div>
      </section>
    </div>
  </div>
</template>

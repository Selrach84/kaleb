/* global axios */
import ApiClient from './ApiClient';

// KALEB: the connection catalog + registry for every channel Chatwoot can bridge.
class Kaleb extends ApiClient {
  constructor() {
    super('kaleb', { accountScoped: true });
  }

  getCatalog() {
    return axios.get(this.url);
  }

  connect(payload) {
    return axios.post(`${this.url}/connections`, payload);
  }

  disconnect(id) {
    return axios.delete(`${this.url}/connections/${id}`);
  }

  recheck(id) {
    return axios.post(`${this.url}/connections/${id}/recheck`);
  }
}

export default new Kaleb();

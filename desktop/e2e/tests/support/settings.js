async function openSettingsSection(page, name) {
  const settings = page.getByRole('dialog', { name: 'Settings', exact: true });
  if (!await settings.isVisible()) {
    await page.getByRole('button', { name: 'Settings', exact: true }).click();
  }
  await settings.getByRole('tab', { name, exact: true }).click();
  return settings.getByRole('tabpanel', { name, exact: true });
}

export async function openAccountSettings(page) {
  const general = await openSettingsSection(page, 'General');
  return general.getByRole('region', { name: 'MoonBit 365 account', exact: true });
}

export async function openPrivacySettings(page) {
  const data = await openSettingsSection(page, 'Data');
  return data.getByRole('region', { name: 'Privacy', exact: true });
}

export async function openNotificationSettings(page) {
  return openSettingsSection(page, 'General');
}

export async function openArchivedChats(page) {
  return openSettingsSection(page, 'Data');
}

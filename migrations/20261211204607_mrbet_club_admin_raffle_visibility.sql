create policy "club admins can view raffle drafts" on public.club_raffles for select to authenticated using (private.is_club_admin());
